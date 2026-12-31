import Foundation
import XCTest
@testable import DocumentModel

final class RestorePublicationTests: XCTestCase {
    func testClosedExportRefusesSameSecondReplacementsAndDoesNotFlushEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "First")
        try store.saveDocument(doc)
        try store.saveManifest(.init(summaries: [NoteCardSummary(from: doc)]))
        let initial = try store.taskEditSnapshot(for: [doc.id])
        XCTAssertEqual(try store.readExportDocument(doc.id, from: initial).richBodyPlainText, "First")
        XCTAssertThrowsError(try store.readExportDocument(UUID(), from: initial))
        doc.richBodyPlainText = "Second"
        try store.saveDocument(doc)
        XCTAssertThrowsError(try store.readExportDocument(doc.id, from: initial))
        let next = try store.taskEditSnapshot(for: [doc.id])
        XCTAssertFalse(initial.matchesExportRevision(next))
        XCTAssertTrue(try next.matchesExportRevision(store.taskEditSnapshot(for: [doc.id])))
        let file = store.noteURL(for: doc.id)
        let before = try Data(contentsOf: file)
        doc.richBodyPlainText = "Pending"
        store.scheduleSaveDocument(doc, debounce: 600)
        XCTAssertThrowsError(try store.readExportDocument(doc.id, from: next))
        XCTAssertEqual(try Data(contentsOf: file), before)
        try store.flushPendingSavesOrThrow()
        doc.isContentTemplate = true
        try store.saveDocument(doc)
        let template = try store.taskEditSnapshot(for: [doc.id])
        XCTAssertThrowsError(try store.readExportDocument(doc.id, from: template))
    }

    func testImportedCopyRequiresCatalogAndFailedSaveKeepsReadablePredecessor() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let catalog = root.appendingPathComponent("manifest.json")
        let doc = VeritasDocument(title: "Imported")
        try fm.createDirectory(at: catalog, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.publishImportedCopy(doc, catalog: .init()))
        XCTAssertFalse(fm.fileExists(atPath: store.noteURL(for: doc.id).path))
        try fm.removeItem(at: catalog)
        try store.saveManifest(.init())
        let published = try store.publishImportedCopy(doc, catalog: .init())
        XCTAssertEqual(published.summaries.map(\.id), [doc.id])
        XCTAssertThrowsError(try store.publishImportedCopy(doc, catalog: published))
        let previous = try Data(contentsOf: store.noteURL(for: doc.id))
        var pending = doc
        pending.title = "Pending"
        pending.pages = [VeritasPage(index: 0)]
        pending.pages[0].width = .nan
        store.scheduleSaveDocument(pending, debounce: 600)
        XCTAssertThrowsError(try store.restoreSnapshot(for: [doc.id]))
        XCTAssertThrowsError(try store.loadDocument(id: doc.id))
        XCTAssertEqual(try Data(contentsOf: store.noteURL(for: doc.id)), previous)
        pending.pages[0].width = 612
        store.scheduleSaveDocument(pending, debounce: 600)
        try store.flushPendingSavesOrThrow()
        XCTAssertEqual(try store.loadDocument(id: doc.id).title, "Pending")
    }

    func testDeniedFlushRetainsSnapshotAndRetriesWithoutAnotherEdit() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(title: "Old")
        try store.saveDocument(doc)
        try store.saveManifest(.init())
        doc.title = "Latest"
        store.scheduleSaveDocument(doc, debounce: 600)
        store.scheduleSaveManifest(.init(summaries: [NoteCardSummary(from: doc)]), debounce: 600)
        let target = store.noteURL(for: doc.id)
        let prior = root.appendingPathComponent("original")
        try fm.moveItem(at: target, to: prior)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.restoreSnapshot(for: [doc.id]))
        XCTAssertThrowsError(try store.flushPendingSavesOrThrow())
        try fm.removeItem(at: target)
        try fm.moveItem(at: prior, to: target)
        let catalog = root.appendingPathComponent("manifest.json")
        try fm.moveItem(at: catalog, to: prior)
        try fm.createDirectory(at: catalog, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.flushPendingSavesOrThrow())
        try fm.removeItem(at: catalog)
        try fm.moveItem(at: prior, to: catalog)
        try store.flushPendingSavesOrThrow()
        let reopened = VeritasLibraryStore(rootDirectory: root)
        XCTAssertEqual(try reopened.loadDocument(id: doc.id).title, "Latest")
        XCTAssertEqual(reopened.loadManifestOrBootstrap().summaries.first?.id, doc.id)
    }

    func testFailedRecoveryBlocksBootstrapAndWritesUntilRecovered() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(title: "Original")
        try store.saveDocument(doc)
        let path = store.noteURL(for: doc.id)
        let original = try Data(contentsOf: path)
        doc.title = "Interrupted"
        try store.saveDocument(doc)
        let journal = root.appendingPathComponent(".restore-before")
        try fm.createDirectory(at: journal, withIntermediateDirectories: false)
        let entry = ["id": doc.id.uuidString, "previous": VeritasLibraryStore.sha256Hex(of: original),
                     "replacement": try VeritasLibraryStore.sha256Hex(ofFile: path)]
        try JSONEncoder().encode([entry]).write(to: journal.appendingPathComponent("pending.json"))
        let blocked = VeritasLibraryStore(rootDirectory: root)
        XCTAssertTrue(blocked.requiresRestoreRecovery)
        XCTAssertTrue(blocked.loadManifestOrBootstrap().summaries.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("manifest.json").path))
        XCTAssertThrowsError(try blocked.saveDocument(doc))
        XCTAssertThrowsError(try blocked.saveManifest(.init()))
        XCTAssertThrowsError(try blocked.deleteDocumentPermanently(id: doc.id))
        XCTAssertThrowsError(try blocked.loadDocument(id: doc.id))
        try original.write(to: journal.appendingPathComponent(path.lastPathComponent))
        let ready = VeritasLibraryStore(rootDirectory: root)
        XCTAssertFalse(ready.requiresRestoreRecovery)
        XCTAssertEqual(try ready.loadDocument(id: doc.id).title, "Original")
    }

    func testRestoreRejectsCompletedInterveningWrites() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(title: "Saved")
        try store.saveDocument(doc)
        try store.saveManifest(.init(summaries: [NoteCardSummary(from: doc)]))
        let snapshot = try store.restoreSnapshot(for: [doc.id])
        let incoming = doc
        doc.title = "Local edit"
        try store.saveDocument(doc)
        XCTAssertThrowsError(try store.publishRestoredNotes([doc.id], manifest: snapshot.manifest,
                                                            expected: snapshot) { _ in incoming })
        let next = try store.restoreSnapshot(for: [doc.id])
        let peer = VeritasDocument(title: "Peer")
        try store.saveManifest(.init(summaries: [NoteCardSummary(from: doc), NoteCardSummary(from: peer)]))
        XCTAssertThrowsError(try store.publishRestoredNotes([doc.id], manifest: next.manifest,
                                                            expected: next) { _ in incoming })
        XCTAssertEqual(try store.loadDocument(id: doc.id).title, "Local edit")
        XCTAssertTrue(store.loadManifestOrBootstrap().summaries.contains { $0.id == peer.id })
    }

    func testRestartAtEachPublicationBoundaryRestoresPreviousLibrary() throws {
        let fm = FileManager.default
        for published in 0...3 {
            let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? fm.removeItem(at: root) }
            let store = VeritasLibraryStore(rootDirectory: root)
            let original = VeritasDocument(title: "Before")
            var changed = original
            changed.title = "After"
            let added = VeritasDocument(title: "Added")
            try store.saveDocument(original)
            try store.saveManifest(.init(summaries: [NoteCardSummary(from: original)]))
            store.flushPendingSaves()
            let files = [store.noteURL(for: original.id), store.noteURL(for: added.id),
                         root.appendingPathComponent("manifest.json")]
            let journal = root.appendingPathComponent(".restore-before", isDirectory: true)
            try fm.createDirectory(at: journal, withIntermediateDirectories: false)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let after = VeritasLibraryStore.LibraryManifest(summaries: [NoteCardSummary(from: changed), NoteCardSummary(from: added)])
            let writes = [try encoder.encode(changed), try encoder.encode(added), try encoder.encode(after)]
            let ids = [original.id, added.id]
            let beforeNote = try Data(contentsOf: files[0])
            let beforeCatalog = try Data(contentsOf: files[2])
            var entries = [[String: String]]()
            for (index, file) in files.enumerated() {
                var entry = ["replacement": VeritasLibraryStore.sha256Hex(of: writes[index])]
                if index < ids.count { entry["id"] = ids[index].uuidString }
                if fm.fileExists(atPath: file.path) {
                    let bytes = try Data(contentsOf: file)
                    entry["previous"] = VeritasLibraryStore.sha256Hex(of: bytes)
                    try bytes.write(to: journal.appendingPathComponent(file.lastPathComponent))
                }
                entries.append(entry)
            }
            let marker = journal.appendingPathComponent("pending.json")
            try encoder.encode(entries).write(to: marker, options: .atomic)
            for index in 0..<published { try writes[index].write(to: files[index], options: .atomic) }

            let restarted = VeritasLibraryStore(rootDirectory: root)
            XCTAssertFalse(fm.fileExists(atPath: marker.path))
            XCTAssertEqual(try Data(contentsOf: files[0]), beforeNote)
            XCTAssertEqual(try Data(contentsOf: files[2]), beforeCatalog)
            XCTAssertFalse(fm.fileExists(atPath: files[1].path))
            XCTAssertEqual(try restarted.loadDocument(id: original.id).title, original.title)
            try restarted.publishRestoredNotes(ids, manifest: after) { $0 == original.id ? changed : added }
            let committed = VeritasLibraryStore(rootDirectory: root)
            XCTAssertEqual(try committed.loadDocument(id: original.id).title, changed.title)
            XCTAssertEqual(try committed.loadDocument(id: added.id).title, added.title)
        }
    }
}
