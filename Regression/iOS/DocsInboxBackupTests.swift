import XCTest
import DocumentModel
@testable import Veritas

final class DocsInboxBackupTests: XCTestCase {
    private func library(in root: URL, withInbox: Bool = false) throws -> VeritasLibraryStore {
        let store = VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
        try store.saveManifest(.init())
        if withInbox {
            var owner = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ Private")
            owner.textBlocks = TextBlockIndex(owner.richBodyPlainText).blocks
            let baseline = try store.restoreSnapshot(for: [])
            var manifest = baseline.manifest
            manifest.taskInbox = try ManagedTaskInbox(owner: owner)
            try store.publishRestoredNotes([], manifest: manifest, expected: baseline) { _ in
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return store
    }

    // TK-27, IT-03, IT-04. No ordinary notes, subjects, or Collections are needed.
    @MainActor
    func testInboxOnlyAcrossAllNativeContainers() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = try library(in: root, withInbox: true)
        let inbox = try XCTUnwrap(source.restoreSnapshot(for: []).manifest.taskInbox)
        let manager = FilesFolderBackupManager()
        let staged = await manager.prepareBackupStagingFolder(store: source)
        let folder = try XCTUnwrap(staged, manager.statusMessage)
        defer { manager.cleanupBackupStagingFolder() }
        XCTAssertFalse(fm.fileExists(atPath: folder.url.appendingPathComponent("Subjects").path))
        let notes = folder.url.appendingPathComponent("Notes")
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: notes.path).isEmpty)
        // Some providers omit empty directories. Only the manifest is required.
        try fm.removeItem(at: notes)
        let zipped = await manager.preparePortableZipBackup(store: source)
        let zip = try XCTUnwrap(zipped, manager.statusMessage)
        defer { try? fm.removeItem(at: zip.url) }
        let archived = await manager.prepareSingleFileCloudBackup(store: source)
        let archive = try XCTUnwrap(archived, manager.statusMessage)
        defer { try? fm.removeItem(at: archive.url) }
        for backup in [folder, zip, archive] {
            let target = try library(in: root)
            XCTAssertEqual(backup.count, 1)
            let count: Int
            if backup.url == folder.url {
                count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
            } else {
                count = await manager.restoreSingleFileCloudBackup(from: backup.url, into: target)
            }
            XCTAssertEqual(count, 1, manager.statusMessage)
            let restored = try target.restoreSnapshot(for: []).manifest
            let copy = try XCTUnwrap(restored.taskInbox, manager.statusMessage)
            XCTAssertEqual(copy.libraryID, inbox.libraryID)
            XCTAssertEqual(copy.revision, inbox.revision)
            XCTAssertEqual(copy.owner.id, inbox.owner.id)
            XCTAssertEqual(copy.owner.richBodyPlainText, inbox.owner.richBodyPlainText)
            XCTAssertEqual(copy.owner.textBlocks?.map(\.id), inbox.owner.textBlocks?.map(\.id))
            XCTAssertTrue(restored.summaries.isEmpty)
            XCTAssertFalse(fm.fileExists(atPath: target.noteURL(for: copy.owner.id).path))
        }
    }

    // BK-11, BK-14. Retain a peer's Inbox even when it is the only remote data.
    @MainActor
    func testRemoteOnlyRetentionAndDivergentPublication() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Backup")
        let manifest = folder.appendingPathComponent("manifest.json")
        let source = try library(in: root, withInbox: true)
        let inbox = try XCTUnwrap(source.restoreSnapshot(for: []).manifest.taskInbox)
        try FilesFolderBackupManager.publishFolder(to: folder, store: source)
        try FilesFolderBackupManager.publishFolder(to: folder, store: source)
        let empty = try library(in: root)
        try FilesFolderBackupManager.publishFolder(to: folder, store: empty)
        XCTAssertNil(try empty.restoreSnapshot(for: []).manifest.taskInbox)

        let before = try Data(contentsOf: manifest)
        let other = try library(in: root, withInbox: true)
        let otherInbox = try XCTUnwrap(other.restoreSnapshot(for: []).manifest.taskInbox)
        XCTAssertThrowsError(try FilesFolderBackupManager.publishFolder(to: folder, store: other))
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        let manager = FilesFolderBackupManager()
        let rejected = await manager.restoreFromCloudFolder(from: folder, into: other, conflictPolicy: .overwriteLocal)
        XCTAssertEqual(rejected, 0)
        XCTAssertEqual(try other.restoreSnapshot(for: []).manifest.taskInbox?.revision, otherInbox.revision)
        let accepted = await manager.restoreFromCloudFolder(from: folder, into: empty)
        XCTAssertEqual(accepted, 1, manager.statusMessage)
        XCTAssertEqual(try empty.restoreSnapshot(for: []).manifest.taskInbox?.revision, inbox.revision)
    }

    @MainActor
    func testOrdinaryNoteCannotShadowTheInboxOwnerInEitherDirection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try library(in: root, withInbox: true)
        let inbox = try XCTUnwrap(source.restoreSnapshot(for: []).manifest.taskInbox)
        let peer = try library(in: root)
        var note = inbox.owner
        note.title = "Ordinary"
        try peer.saveDocument(note)
        let manager = FilesFolderBackupManager()
        for (sender, recipient) in [(source, peer), (peer, source)] {
            let folder = root.appendingPathComponent(UUID().uuidString)
            try FilesFolderBackupManager.publishFolder(to: folder, store: sender)
            let manifest = folder.appendingPathComponent("manifest.json")
            let bytes = try Data(contentsOf: manifest)
            XCTAssertThrowsError(try FilesFolderBackupManager.publishFolder(to: folder, store: recipient))
            XCTAssertEqual(try Data(contentsOf: manifest), bytes)
            let rejected = await manager.restoreFromCloudFolder(from: folder, into: recipient, conflictPolicy: .overwriteLocal)
            XCTAssertEqual(rejected, 0)
            XCTAssertEqual(try peer.loadDocument(id: note.id).title, "Ordinary")
            XCTAssertNil(try peer.restoreSnapshot(for: []).manifest.taskInbox)
            XCTAssertEqual(try source.restoreSnapshot(for: []).manifest.taskInbox?.revision, inbox.revision)
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.noteURL(for: note.id).path))
        }
    }
}
