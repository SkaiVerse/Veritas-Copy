import Foundation
import XCTest
@testable import DocumentModel

final class CodexNoteBoundaryTests: XCTestCase {
    func testMisfiledNotesCannotChangeTheRealOwnerInAnyLayout() throws {
        for layout in [CanvasLayoutMode.seamless, .singlePage, .whiteboard, .textDocument] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = VeritasLibraryStore(rootDirectory: root)
            let wrong = UUID()
            let real = VeritasDocument(title: "Original", layoutMode: layout)
            try store.saveDocument(real)
            let realURL = store.noteURL(for: real.id)
            let original = try Data(contentsOf: realURL)
            var decoy = real
            decoy.title = "Misfiled"
            decoy.pages[0].tags = ["#misfiled"]
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let payload = try encoder.encode(decoy)
            try payload.write(to: store.noteURL(for: wrong), options: .atomic)
            XCTAssertThrowsError(try store.loadDocument(id: wrong)) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
            }
            XCTAssertEqual(store.renameLibraryTag(from: "#misfiled", to: "#changed"), 0)
            XCTAssertEqual(try Data(contentsOf: realURL), original)
            XCTAssertEqual(try Data(contentsOf: store.noteURL(for: wrong)), payload)
            XCTAssertEqual(try store.loadDocument(id: real.id).title, "Original")
        }
    }

    func testLegacyPruneCannotDiscardMediaWhenAnyNoteIsUnreadable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let id = UUID()
        let legacy = store.assetDirectory(for: id)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let media = legacy.appendingPathComponent("held.png")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: media)
        let broken = store.notesDirectory.appendingPathComponent(id.uuidString + ".veritas.JSON")
        try Data("{".utf8).write(to: broken)
        XCTAssertEqual(store.consolidateLegacyAssets().filesConsolidated, 0)
        XCTAssertEqual(store.cleanUpUnusedAssets().fileCount, 0)
        XCTAssertEqual(try Data(contentsOf: media), bytes)
        try FileManager.default.removeItem(at: broken)
        XCTAssertEqual(store.consolidateLegacyAssets().filesConsolidated, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.path))
    }

    func testMissingAndDamagedManifestWithoutInboxNeverBootstrapOverAnOwnerConflict() throws {
        for damaged in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = VeritasLibraryStore(rootDirectory: root)
            let original = VeritasDocument(title: "B")
            try store.saveDocument(original)
            try store.flushPendingSavesOrThrow()
            let a = store.noteURL(for: UUID())
            let data = try Data(contentsOf: store.noteURL(for: original.id))
            try data.write(to: a)
            let manifest = root.appendingPathComponent("manifest.json")
            let bad = Data("{".utf8)
            if damaged { try bad.write(to: manifest) }
            let reader = VeritasLibraryStore(rootDirectory: root)
            let result = reader.loadManifestOrBootstrap()
            XCTAssertTrue(reader.requiresRestoreRecovery)
            XCTAssertEqual(result.summaries.map(\.id), [original.id])
            XCTAssertThrowsError(try reader.saveManifest(result))
            XCTAssertEqual(try Data(contentsOf: a), data)
            XCTAssertEqual(try Data(contentsOf: store.noteURL(for: original.id)), data)
            if damaged {
                XCTAssertEqual(try Data(contentsOf: manifest), bad)
                let copies = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix("manifest.corrupt-") }
                XCTAssertTrue(copies.contains { (try? Data(contentsOf: $0)) == bad })
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path))
            }
        }
    }

    func testMissingManifestRecoversValidNotesAndEmptyFirstLaunchStillBootstraps() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let first = store.loadManifestOrBootstrap()
        XCTAssertEqual(first.summaries.count, 1)
        let id = try XCTUnwrap(first.summaries.first?.id)
        try store.flushPendingSavesOrThrow()
        let original = try Data(contentsOf: store.noteURL(for: id))
        try FileManager.default.removeItem(at: root.appendingPathComponent("manifest.json"))
        let reader = VeritasLibraryStore(rootDirectory: root)
        XCTAssertEqual(reader.loadManifestOrBootstrap().summaries.map(\.id), [id])
        XCTAssertFalse(reader.requiresRestoreRecovery)
        XCTAssertEqual(try Data(contentsOf: reader.noteURL(for: id)), original)
    }

    func testExpiredMismatchCannotDeleteAnotherOwnersBytesOrHideTheFailedSummary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let real = VeritasDocument(title: "B")
        let wrong = VeritasDocument(title: "A")
        let eligible = VeritasDocument(title: "Expired")
        try store.saveDocument(real)
        try store.saveDocument(eligible)
        let bytes = try Data(contentsOf: store.noteURL(for: real.id))
        try bytes.write(to: store.noteURL(for: wrong.id))
        var catalog = VeritasLibraryStore.LibraryManifest()
        catalog.summaries = [wrong, eligible, real].map { NoteCardSummary(from: $0) }
        catalog.summaries[0].deletedAt = Date(timeIntervalSince1970: 1234)
        catalog.summaries[1].deletedAt = Date(timeIntervalSince1970: 1234)
        try store.saveManifest(catalog)
        let retained = store.loadManifestOrBootstrap()
        XCTAssertEqual(Set(retained.summaries.map(\.id)), Set([wrong.id, real.id]))
        XCTAssertThrowsError(try store.deleteDocumentPermanently(id: wrong.id))
        XCTAssertTrue(store.deleteDocumentsPermanently(ids: [wrong.id]).isEmpty)
        XCTAssertEqual(try Data(contentsOf: store.noteURL(for: wrong.id)), bytes)
        XCTAssertEqual(try Data(contentsOf: store.noteURL(for: real.id)), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.noteURL(for: eligible.id).path))
    }

    func testColdRebuildCannotReplayOlderEditsOrRemovalAfterReplacement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(title: "Original")
        doc.pages[0].tags = ["#original"]
        try store.saveDocument(doc)
        var catalog = VeritasLibraryStore.LibraryManifest()
        catalog.summaries = [NoteCardSummary(from: doc)]
        try store.saveManifest(catalog)
        _ = store.loadManifestOrBootstrap()
        doc.pages[0].tags = ["#scheduled"]
        store.scheduleSaveDocument(doc, debounce: 60)
        doc.pages[0].tags = ["#newest"]
        try store.saveDocument(doc)
        try store.flushPendingSavesOrThrow()
        XCTAssertEqual(store.loadAllTaggedPages().flatMap(\.tags), ["#newest"])
        try store.deleteDocumentPermanently(id: doc.id)
        doc.pages[0].tags = ["#recreated"]
        try store.saveDocument(doc)
        try store.flushPendingSavesOrThrow()
        XCTAssertEqual(store.loadAllTaggedPages().flatMap(\.tags), ["#recreated"])
        XCTAssertEqual(try store.loadDocument(id: doc.id).pages[0].tags, ["#recreated"])
    }

    func testSameNamesAndCountDoNotValidateStaleTagsAfterAtomicReplacement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var a = VeritasDocument(title: "A")
        var b = VeritasDocument(title: "B")
        a.pages[0].tags = ["#before"]
        b.pages[0].tags = ["#keep"]
        try store.saveDocument(a)
        try store.saveDocument(b)
        var catalog = VeritasLibraryStore.LibraryManifest()
        catalog.summaries = [a, b].map { NoteCardSummary(from: $0) }
        try store.saveManifest(catalog)
        try store.flushPendingSavesOrThrow()
        XCTAssertEqual(Set(store.loadAllTaggedPages().map(\.noteID)), Set([a.id, b.id]))
        let bData = try Data(contentsOf: store.noteURL(for: b.id))
        try bData.write(to: store.noteURL(for: a.id), options: .atomic)
        for reader in [store, VeritasLibraryStore(rootDirectory: root)] {
            _ = reader.loadManifestOrBootstrap()
            try reader.flushPendingSavesOrThrow()
            XCTAssertEqual(reader.loadAllTaggedPages().map(\.noteID), [b.id])
            XCTAssertThrowsError(try reader.loadDocument(id: a.id))
            XCTAssertEqual(try Data(contentsOf: reader.noteURL(for: b.id)), bData)
        }
    }
}
