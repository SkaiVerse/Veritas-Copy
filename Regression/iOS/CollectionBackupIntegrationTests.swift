import XCTest
import DocumentModel
@testable import Veritas

final class CollectionBackupIntegrationTests: XCTestCase {
    // CL-11, CL-12. Exercise the actual coordinator, ZIP extractor and compressed legacy container.
    @MainActor
    func testCollectionsOnlyBackupsAndSingleNotePrivacy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FilesFolderBackupManager()
        let library = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        try library.saveManifest(.init())
        // CL-36. Restore advanced settings through every native backup route.
        let field = CollectionField(name: "Status", kind: .checkbox)
        var config = CollectionViewConfiguration()
        config.filters = [.init(field.id, .equals, .checkbox(false))]
        config.sorts = [.init(field.id, ascending: false)]
        config.grouping = .init(field.id)
        config.presentation.order = [field.id]
        let item = try await library.collections.create(VeritasCollection(
            name: "Private record set", fields: [field],
            views: [CollectionSavedView(), CollectionSavedView(name: "Open", configuration: config)]
        ))
        // CL-48. The original schema 2 fixture above remains in this mixed backup.
        let option = CollectionChoice(name: "Priority")
        let column = CollectionField(name: "Label", kind: .singleChoice, choices: [option])
        var settings = CollectionViewConfiguration()
        settings.grouping = .init(column.id)
        let board = CollectionSavedView(name: "Tasks", layout: .kanban, configuration: settings)
        var card = try board.newCard(in: [column], column: option.id)
        card.pageText = "Private page body"
        let other = try await library.collections.create(VeritasCollection(
            name: "Trash", fields: [column], records: [card],
            views: [board, CollectionSavedView(name: "Cards", layout: .gallery)]
        ))
        let trash = try await library.collections.trash(id: other.id, revision: other.revision)

        let preparedFolder = await manager.prepareBackupStagingFolder(store: library)
        let folder = try XCTUnwrap(preparedFolder)
        defer { manager.cleanupBackupStagingFolder() }
        let preparedZip = await manager.preparePortableZipBackup(store: library)
        let zip = try XCTUnwrap(preparedZip)
        defer { try? FileManager.default.removeItem(at: zip.url) }
        let preparedLegacy = await manager.prepareSingleFileCloudBackup(store: library)
        let legacy = try XCTUnwrap(preparedLegacy)
        defer { try? FileManager.default.removeItem(at: legacy.url) }

        for backup in [folder, zip, legacy] {
            XCTAssertEqual(backup.count, 2)
            let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
            try target.saveManifest(.init())
            if backup.url == folder.url {
                _ = await manager.restoreFromCloudFolder(from: backup.url, into: target)
            } else {
                _ = await manager.restoreSingleFileCloudBackup(from: backup.url, into: target)
            }
            XCTAssertNil(manager.conflictNoticeMessage, manager.statusMessage)
            let restored = try await target.collections.load(id: item.id)
            XCTAssertEqual(restored.views, item.views)
            let deleted = try await target.collections.load(id: trash.id)
            XCTAssertEqual(deleted.deletedAt, trash.deletedAt)
            XCTAssertEqual(deleted.views, trash.views)
            XCTAssertEqual(deleted.records, [card])
        }

        var note = VeritasDocument()
        let geometry = CollectionPlacement.at(Vec2(190, 180), in: note, size: .compact)
        try note.setCollectionReferences([.init(collectionID: item.id, viewID: item.views[0].id, placement: geometry),
                                          .init(collectionID: other.id, viewID: board.id)])
        let data = try PDFAndExportManager.exportVeritasArchive(document: note)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(item.name))
        let decoded = try PDFAndExportManager.importVeritasArchive(from: data)
        XCTAssertEqual(decoded.document.collectionReferences, note.collectionReferences)
        let noteJSON = try JSONEncoder().encode(decoded.document)
        XCTAssertFalse(String(decoding: noteJSON, as: UTF8.self).contains("Private page body"))
        XCTAssertFalse(String(decoding: noteJSON, as: UTF8.self).contains(item.name))
        var copy = decoded.document
        copy.renewIdentityForCopy()
        XCTAssertEqual(copy.collectionReferences.first?.placement, geometry)
        XCTAssertNotEqual(copy.collectionReferences.first?.id, note.collectionReferences.first?.id)
        XCTAssertEqual(copy.collectionReferences.first?.collectionID, item.id)
    }

    // CL-11 through CL-14. A damaged payload must leave the note recoverable and
    // its reference unresolved. A pre-Collections backup must leave the local file alone.
    @MainActor
    func testMixedFolderFailureAndPreCollectionsRestore() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let manager = FilesFolderBackupManager()
        let library = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Target"))
        try library.saveManifest(.init())
        try target.saveManifest(.init())
        var note = VeritasDocument()
        try library.saveDocument(note)
        let oldArchive = await manager.prepareSingleFileCloudBackup(store: library)
        let old = try XCTUnwrap(oldArchive)
        defer { try? fm.removeItem(at: old.url) }
        XCTAssertEqual(old.count, 1)

        let item = try await library.collections.create(VeritasCollection(name: "Shared"))
        let reference = CollectionReference(collectionID: item.id, viewID: item.views[0].id,
                                            placement: .at(Vec2(140, 200), in: note))
        try note.setCollectionReferences([reference])
        try library.saveDocument(note)
        let prepared = await manager.prepareBackupStagingFolder(store: library)
        let folder = try XCTUnwrap(prepared)
        defer { manager.cleanupBackupStagingFolder() }
        XCTAssertEqual(folder.count, 2)
        let payloads = try fm.contentsOfDirectory(at: folder.url.appendingPathComponent("Collections"),
                                                  includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(payloads.first)
        let original = try Data(contentsOf: file)
        try Data("corrupt".utf8).write(to: file)
        let count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 1)
        XCTAssertNotNil(manager.conflictNoticeMessage)
        XCTAssertEqual(try target.loadDocument(id: note.id).collectionReferences, [reference])
        let missing = try await target.collections.resolve(reference)
        XCTAssertEqual(missing, .missingCollection)

        manager.clearConflictNotice()
        try original.write(to: file)
        _ = await manager.restoreFromCloudFolder(from: folder.url, into: target, conflictPolicy: .keepLocal)
        let restored = try await target.collections.load(id: item.id)
        let available = try await target.collections.resolve(reference)
        XCTAssertEqual(available, .available)
        let overwritten = await manager.restoreSingleFileCloudBackup(from: old.url, into: target, conflictPolicy: .overwriteLocal)
        XCTAssertEqual(overwritten, 1)
        XCTAssertNil(manager.conflictNoticeMessage)
        let unchanged = try await target.collections.load(id: item.id)
        XCTAssertEqual(unchanged, restored)
    }
}
