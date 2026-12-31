import XCTest
import DocumentModel
@testable import Veritas

final class CodexLegacyRestoreTests: XCTestCase {
    @MainActor
    func testLegacyFolderCannotUseAnotherNotesIDAsAnOverwriteTarget() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Local"))
        let source = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        var note = VeritasDocument(title: "Local")
        try target.saveDocument(note)
        var catalog = VeritasLibraryStore.LibraryManifest()
        catalog.summaries = [NoteCardSummary(from: note)]
        try target.saveManifest(catalog)
        let original = try Data(contentsOf: target.noteURL(for: note.id))
        note.title = "Incoming"
        try source.saveDocument(note)
        let backup = root.appendingPathComponent("Backup")
        let notes = backup.appendingPathComponent("Notes")
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)
        let wrong = notes.appendingPathComponent(UUID().uuidString + ".veritas.json")
        try fm.copyItem(at: source.noteURL(for: note.id), to: wrong)
        let manager = FilesFolderBackupManager()
        let refused = await manager.restoreFromCloudFolder(from: backup, into: target, conflictPolicy: .overwriteLocal)
        XCTAssertEqual(refused, 0)
        XCTAssertEqual(try Data(contentsOf: target.noteURL(for: note.id)), original)
        let right = notes.appendingPathComponent(note.id.uuidString + ".veritas.json")
        try fm.moveItem(at: wrong, to: right)
        let accepted = await manager.restoreFromCloudFolder(from: backup, into: target, conflictPolicy: .overwriteLocal)
        XCTAssertEqual(accepted, 1, manager.statusMessage)
        XCTAssertEqual(try target.loadDocument(id: note.id).title, "Incoming")
    }
}
