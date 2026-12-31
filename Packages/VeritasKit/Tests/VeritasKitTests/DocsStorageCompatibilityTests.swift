import Foundation
import XCTest
@testable import DocumentModel

/// Frozen fields from 9d71ffe, deliberately independent of future production types.
/// These fixtures describe the downgrade hazard, never a writer for user data.
final class DocsStorageCompatibilityTests: XCTestCase {
    func testManagedInboxRestoreRequiresMatchingOwnerInventoryAndAllAssetBytes() throws {
        let library = UUID()
        var owner = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ One\n☑ Two")
        let first = TextBlock(), second = TextBlock()
        owner.textBlocks = [first, second]
        let bytes = Data("fixture".utf8)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "jpg")
        var style = TextPageStyle()
        style.coverFilename = name
        style.backdropFilename = name
        owner.textPageStyle = style
        let role = TaskInbox.Registration(libraryID: library, ownerID: owner.id)
        let ids = [first.id, second.id]
        let assets = [name: bytes]
        func check(_ local: [TaskInbox.Registration], owners: [VeritasDocument] = [],
                   inventory: [UUID], files: [String: Data]) throws -> TaskInbox.State {
            try TaskInbox.inspectRestore(libraryID: library, local: local, localOwners: owners,
                                         incoming: [role], candidates: [owner], ordinaryIDs: [],
                                         taskIDs: inventory, assets: files)
        }
        let valid = try check([], inventory: ids, files: assets)
        XCTAssertEqual(valid, .registered(owner.id, TextTaskRow.rows(in: owner)))
        XCTAssertEqual(try check([role], inventory: ids, files: assets), valid)
        XCTAssertThrowsError(try check([role], owners: [owner], inventory: ids, files: assets))
        XCTAssertThrowsError(try check([.init(libraryID: library, ownerID: UUID())], inventory: ids, files: assets))
        XCTAssertThrowsError(try check([], inventory: [second.id, first.id], files: assets))
        XCTAssertThrowsError(try check([], inventory: [first.id], files: assets))
        XCTAssertThrowsError(try check([], inventory: ids, files: [:]))
        XCTAssertThrowsError(try check([], inventory: ids, files: [name: Data([1])]))
        XCTAssertThrowsError(try check([], inventory: ids, files: [name: bytes, "unexpected": bytes]))
    }

    func testManagedInboxDoesNotInferOwnershipOrReplaceMissingData() throws {
        let library = UUID()
        let ordinary = VeritasDocument(title: "Inbox", layoutMode: .textDocument)
        var owner = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ One\n☑ Two")
        owner.textBlocks = [TextBlock(), TextBlock()]
        let registration = TaskInbox.Registration(libraryID: library, ownerID: owner.id)
        func inspect(_ registrations: [TaskInbox.Registration], _ candidates: [VeritasDocument],
                     publicIDs: Set<UUID> = []) throws -> TaskInbox.State {
            try TaskInbox.inspect(libraryID: library, registrations: registrations, candidates: candidates,
                                  ordinaryIDs: publicIDs.union([ordinary.id]))
        }
        XCTAssertEqual(try inspect([], []), .unallocated)
        XCTAssertEqual(try inspect([registration], [owner]), .registered(owner.id, TextTaskRow.rows(in: owner)))
        XCTAssertThrowsError(try inspect([], [owner])) { XCTAssertEqual($0 as? TaskInbox.Failure, .orphan) }
        XCTAssertThrowsError(try inspect([registration], [])) { XCTAssertEqual($0 as? TaskInbox.Failure, .missingOwner) }
        XCTAssertThrowsError(try inspect([registration, registration], [owner]))
        XCTAssertThrowsError(try inspect([registration], [owner, owner]))
        XCTAssertThrowsError(try inspect([registration], [ordinary]))
        XCTAssertThrowsError(try inspect([registration], [owner], publicIDs: [owner.id]))
        XCTAssertThrowsError(try inspect([.init(libraryID: UUID(), ownerID: owner.id)], [owner]))
        var invalid = owner
        invalid.dailyDate = TextNoteDay(Date())
        XCTAssertThrowsError(try inspect([registration], [invalid]))
        invalid = owner
        invalid.deletedAt = Date()
        XCTAssertThrowsError(try inspect([registration], [invalid]))
        invalid = owner
        invalid.textBlocks = nil
        XCTAssertThrowsError(try inspect([registration], [invalid])) { XCTAssertEqual($0 as? TaskInbox.Failure, .invalidTask) }
        XCTAssertEqual(ordinary.title, "Inbox")
    }

    func testOrdinaryTaskRoundTripKeepsReminderIdentityWithoutCreatingAnOwner() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var source = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ One\n☑ Done")
        source.textBlocks = [TextBlock(), TextBlock()]
        source.textBlocks?[0].task = .init(priority: .high, scheduled: now, due: now.addingTimeInterval(3600),
                                           reminder: now.addingTimeInterval(61))
        source.textBlocks?[1].task = .init(reminder: now.addingTimeInterval(60))
        let original = try TextTaskRow.checkedRows(in: source)
        let expected = original.compactMap(TextBlockReminder.init)
        XCTAssertEqual(expected.count, 1)
        try store.saveDocument(source)
        try store.saveManifest(.init(summaries: [NoteCardSummary(from: source)]))
        let baseline = try store.taskEditSnapshot(for: [source.id])
        let reopened = try store.loadDocument(id: source.id)
        try store.publishRestoredNotes([source.id], manifest: baseline.manifest, expected: baseline) { _ in reopened }
        let reader = VeritasLibraryStore(rootDirectory: root)
        let doc = try reader.loadDocument(id: source.id)
        let rows = try TextTaskRow.checkedRows(in: doc)
        XCTAssertEqual(rows.map(\.id), original.map(\.id))
        XCTAssertEqual(rows.map(\.details), original.map(\.details))
        XCTAssertNil(doc.dailyDate)
        let actual = rows.compactMap(TextBlockReminder.init)
        XCTAssertEqual(TextBlockReminder.pending(actual + actual, now: now), expected)
        XCTAssertEqual(try reader.taskEditSnapshot(for: [doc.id]).manifest.summaries.map(\.id), [source.id])
    }

    func testTaskPublicationRejectsAmbiguousMissingTrashedAndPendingOwners() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ One")
        var card = NoteCardSummary(from: doc)
        try store.saveManifest(.init(summaries: [card]))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id]))
        try store.saveDocument(doc)
        let original = try Data(contentsOf: store.noteURL(for: doc.id))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id, doc.id]))
        try store.saveManifest(.init(summaries: [card, card]))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id]))
        card.deletedAt = Date()
        try store.saveManifest(.init(summaries: [card]))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id]))
        card.deletedAt = nil
        try store.saveManifest(.init(summaries: [card]))
        let baseline = try store.taskEditSnapshot(for: [doc.id])
        var other = doc
        other.title = "Competing edit"
        store.scheduleSaveDocument(other, debounce: 600)
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id]))
        XCTAssertThrowsError(try store.publishRestoredNotes([doc.id], manifest: baseline.manifest, expected: baseline) { _ in doc })
        XCTAssertEqual(try Data(contentsOf: store.noteURL(for: doc.id)), original)
        try store.flushPendingSavesOrThrow()
        XCTAssertEqual(try store.loadDocument(id: doc.id).title, other.title)
    }

    func testRecordTreeSurvivesCopyTrashAndBothBackupRepresentations() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = CollectionStore(libraryRoot: root)
        let child = VeritasCollection(name: "Child", records: [CollectionRecord(pageText: "Leaf")])
        var row = CollectionRecord(pageText: "Body")
        var doc = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: "Body")
        doc.textBlocks = [TextBlock()]
        try doc.setCollectionReferences([CollectionReference(collectionID: child.id, viewID: child.views[0].id,
                                                             placement: .init(.text(0)))])
        row.docsBody = try CollectionRecordBody(document: doc, assets: [:], collections: [child])
        let original = try await source.create(VeritasCollection(name: "Parent", records: [row]))
        XCTAssertEqual(original.schemaVersion, 6)
        XCTAssertEqual(original.records.first?.docsBody?.version, 2)
        let copy = try await source.duplicate(id: original.id, revision: original.revision, named: "Copy")
        let trash = try await source.trash(id: copy.id, revision: copy.revision)
        let legacy = try source.legacyBackupFiles()
        var payloads = [String: Data]()
        let folder = try LibraryCollectionBackup.stage(from: source) { payloads[$0] = $1 }
        for useFolder in [false, true] {
            let target = CollectionStore(libraryRoot: root.appendingPathComponent(UUID().uuidString))
            let report: CollectionRestoreReport
            if useFolder {
                report = folder.restore(into: target, policy: .overwriteLocal) { try XCTUnwrap(payloads[$0]) }
            } else {
                report = target.restoreLegacyBackupFiles(legacy, policy: .overwriteLocal)
            }
            XCTAssertEqual(report.restored, 2)
            XCTAssertEqual(report.failed, 0)
            let loaded = try await target.load(id: original.id)
            XCTAssertEqual(loaded.records, original.records)
            XCTAssertEqual(loaded.views, original.views)
            XCTAssertNotEqual(loaded.revision, original.revision)
            let recovered = try await target.load(id: trash.id)
            XCTAssertEqual(recovered.deletedAt, trash.deletedAt)
            let restored = try await target.restore(id: recovered.id, revision: recovered.revision)
            XCTAssertEqual(restored.records.first?.docsBody?.collections, [child])
            do {
                _ = try await target.save(original)
                XCTFail("Restore must invalidate pre-restore drafts")
            } catch {
                XCTAssertEqual(error as? CollectionStoreError, .staleRevision(original.id))
            }
        }
    }

    func testFutureCollectionCannotReplaceKnownGoodBackupOrLocalCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = CollectionStore(libraryRoot: root)
        let item = try await source.create(VeritasCollection(name: "Existing"))
        let filename = item.id.uuidString + ".collection.json"
        let url = root.appendingPathComponent("Collections").appendingPathComponent(filename)
        let bytes = try Data(contentsOf: url)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        fields["schemaVersion"] = VeritasCollection.currentSchemaVersion + 1
        let future = try JSONSerialization.data(withJSONObject: fields)
        var published = [String: Data]()
        let previous = try LibraryCollectionBackup.stage(from: source) { published[$0] = $1 }
        let rejected = source.restoreLegacyBackupFiles([filename: future], policy: .overwriteLocal)
        XCTAssertEqual(rejected.failed, 1)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        var edited = item
        edited.name = "Changed"
        _ = try await source.save(edited)
        XCTAssertThrowsError(try LibraryCollectionBackup.stage(from: source, replacing: previous) { _, _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        try future.write(to: url, options: .atomic)
        XCTAssertThrowsError(try LibraryCollectionBackup.stage(from: source, replacing: previous) { _, _ in
            XCTFail("An incompatible replacement reached the provider")
        })
        let recovery = CollectionStore(libraryRoot: root.appendingPathComponent("Recovery"))
        let result = previous.restore(into: recovery, policy: .overwriteLocal) { try XCTUnwrap(published[$0]) }
        XCTAssertEqual(result.restored, 1)
        let recovered = try await recovery.load(id: item.id)
        XCTAssertEqual(recovered.name, "Existing")
        XCTAssertEqual(try Data(contentsOf: url), future)
    }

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
