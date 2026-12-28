import Foundation
import XCTest
@testable import DocumentModel

final class RestorePublicationTests: XCTestCase {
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
