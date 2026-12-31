import XCTest
@testable import DocumentModel

final class ManagedTaskInboxTests: XCTestCase {
    private func owner(_ text: String) -> VeritasDocument {
        var document = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: text)
        document.textBlocks = TextBlockIndex(text).blocks
        return document
    }

    func testOnlyIndexedTasksCanAllocateAnInbox() throws {
        XCTAssertThrowsError(try ManagedTaskInbox(owner: owner("")))
        XCTAssertThrowsError(try ManagedTaskInbox(owner: owner("○ One\nUnexpected paragraph")))
        var invalid = owner("○ One")
        invalid.textBlocks = nil
        XCTAssertThrowsError(try ManagedTaskInbox(owner: invalid))
        let first = try ManagedTaskInbox(owner: owner("○ One"))
        XCTAssertThrowsError(try first.validate(ordinaryIDs: [first.owner.id]))
        var emptied = first.owner
        emptied.richBodyPlainText = ""
        emptied.textBlocks = [TextBlock()]
        let last = try first.replacing(with: emptied)
        XCTAssertEqual(last.owner.id, first.owner.id)
        XCTAssertTrue(last.descends(from: first))
    }

    func testRestoreFollowsLineageAndRejectsForksAndForeignOwners() throws {
        var a = VeritasLibraryStore.LibraryManifest()
        let first = try ManagedTaskInbox(owner: owner("○ One"))
        a.taskInbox = first
        var b = a
        b.taskInbox = try first.replacing(with: first.owner)
        var fork = a
        fork.taskInbox = try first.replacing(with: first.owner)
        try b.mergeTaskInbox(from: a)
        XCTAssertNotEqual(b.taskInbox?.revision, first.revision)
        try a.mergeTaskInbox(from: b)
        XCTAssertEqual(a.taskInbox, b.taskInbox)
        XCTAssertThrowsError(try a.mergeTaskInbox(from: fork))
        fork.taskInbox = try ManagedTaskInbox(owner: owner("○ One"))
        XCTAssertThrowsError(try a.mergeTaskInbox(from: fork))
        XCTAssertEqual(a.taskInbox, b.taskInbox)
    }

    func testSaveAndDebounceCannotEraseInboxOrExposeItInNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        try store.saveManifest(.init())
        let before = try store.restoreSnapshot(for: [])
        let inbox = try ManagedTaskInbox(owner: owner("○ One"))
        var catalog = before.manifest
        catalog.taskInbox = inbox
        XCTAssertThrowsError(try store.saveManifest(catalog))
        try store.publishRestoredNotes([], manifest: catalog, expected: before) { _ in throw TextBlockError.stale }
        XCTAssertThrowsError(try store.saveDocument(inbox.owner))
        store.scheduleSaveDocument(inbox.owner)
        try store.saveManifest(before.manifest)
        store.scheduleSaveManifest(before.manifest)
        try store.flushPendingSavesOrThrow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.noteURL(for: inbox.owner.id).path))
        let reopened = VeritasLibraryStore(rootDirectory: root)
        XCTAssertEqual(try reopened.readTaskInbox()?.revision, inbox.revision)
        XCTAssertTrue(try reopened.restoreSnapshot(for: []).manifest.summaries.isEmpty)
        XCTAssertThrowsError(try reopened.publishRestoredNotes([], manifest: catalog, expected: before) { _ in
            throw TextBlockError.stale
        })
        let copy = root.appendingPathComponent(".task-inbox.json")
        try FileManager.default.removeItem(at: copy)
        XCTAssertThrowsError(try reopened.readTaskInbox())
        XCTAssertThrowsError(try reopened.saveManifest(before.manifest))
        XCTAssertThrowsError(try reopened.restoreSnapshot(for: []))
    }
}
