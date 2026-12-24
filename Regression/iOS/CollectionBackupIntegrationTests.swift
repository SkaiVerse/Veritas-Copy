import XCTest
import DocumentModel
@testable import Veritas

final class CollectionBackupIntegrationTests: XCTestCase {
    // CL-87, CL-88. One shared page and two note placements across all native containers.
    @MainActor
    func testLinkedSchemaFourLibraryAcrossAllContainers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        try source.saveManifest(.init())
        let manager = FilesFolderBackupManager()
        let related = try await source.collections.create(.init(name: "Destination", records: [
            CollectionRecord(pageText: "Related body")
        ]))
        let relation = CollectionRelation(collectionID: related.id, recordID: related.records[0].id)
        let links = CollectionField(name: "Links", kind: .relation)
        let points = CollectionField(name: "Score", kind: .number)
        var config = CollectionViewConfiguration()
        config.summaries = [.init(points.id, .sum, scope: .all)]
        let view = CollectionSavedView(name: "Cards", layout: .gallery, configuration: config)
        let record = CollectionRecord(values: [links.id: .relation([relation]), points.id: .number(12)],
                                      pageText: "Shared text")
        let shared = try await source.collections.create(.init(name: "Shared", fields: [links, points],
                                                               records: [record], views: [view]))
        _ = try await source.collections.trash(id: related.id, revision: related.revision)
        var notes = [VeritasDocument]()
        for mode in [CanvasLayoutMode.textDocument, .whiteboard] {
            var note = VeritasDocument(layoutMode: mode)
            let position = mode == .textDocument ? CollectionPlacement(.text(0)) : .at(Vec2(-900, 600), in: note)
            try note.setCollectionReferences([.init(collectionID: shared.id, viewID: view.id, placement: position)])
            try source.saveDocument(note)
            notes.append(note)
        }
        let staged = await manager.prepareBackupStagingFolder(store: source)
        let folder = try XCTUnwrap(staged)
        defer { manager.cleanupBackupStagingFolder() }
        let zipped = await manager.preparePortableZipBackup(store: source)
        let zip = try XCTUnwrap(zipped)
        defer { try? FileManager.default.removeItem(at: zip.url) }
        let archived = await manager.prepareSingleFileCloudBackup(store: source)
        let legacy = try XCTUnwrap(archived)
        defer { try? FileManager.default.removeItem(at: legacy.url) }
        for backup in [folder, zip, legacy] {
            let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
            try target.saveManifest(.init())
            XCTAssertEqual(backup.count, 4)
            if backup.url == folder.url {
                _ = await manager.restoreFromCloudFolder(from: folder.url, into: target)
            } else {
                _ = await manager.restoreSingleFileCloudBackup(from: backup.url, into: target)
            }
            XCTAssertNil(manager.conflictNoticeMessage, manager.statusMessage)
            let item = try await target.collections.load(id: shared.id)
            XCTAssertEqual(item.views, shared.views)
            XCTAssertEqual(item.records, shared.records)
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            XCTAssertEqual(result.summaries[points.id], .number(12))
            for note in notes {
                let copy = try target.loadDocument(id: note.id)
                XCTAssertEqual(copy.collectionReferences, note.collectionReferences)
                let link = try XCTUnwrap(copy.collectionReferences.first)
                let available = try await target.collections.resolve(link)
                XCTAssertEqual(available, .available)
                XCTAssertFalse(String(decoding: try JSONEncoder().encode(copy), as: UTF8.self).contains("Shared text"))
            }
            let before = try await target.collections.resolve(relation)
            XCTAssertEqual(before, .trashed)
            let trash = try await target.collections.load(id: related.id)
            _ = try await target.collections.restore(id: trash.id, revision: trash.revision)
            let after = try await target.collections.resolve(relation)
            XCTAssertEqual(after, .available)
        }
    }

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
