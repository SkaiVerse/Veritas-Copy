import XCTest
import DocumentModel
@testable import Veritas

final class DocsCollectionStartTests: XCTestCase {
    private enum Interrupted: Error { case write }

    func testLayoutDefaultsAndFirstBoardCards() throws {
        for layout in [CollectionSavedView.Layout.table, .gallery, .kanban] {
            let item = try DocsCollectionPlacement.starter("  Plans ", layout: layout)
            XCTAssertEqual(item.name, "Plans")
            XCTAssertEqual(item.fields.map(\.name), ["Title", "Items"])
            let view = try XCTUnwrap(item.views.first)
            XCTAssertEqual(view.layout, layout)
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            XCTAssertEqual(result.count, 3)
            XCTAssertEqual(Set(item.records.map(\.id)).count, 3)
            let preview = try CollectionPreview.sample(item, view: view, docs: true)
            let targets = try XCTUnwrap(preview.docs)
            XCTAssertEqual(targets.recordIDs.count, preview.rows.count)
            XCTAssertEqual(targets.fields.count, preview.headings.count)
            XCTAssertEqual(targets.recordIDs.compactMap { $0 }, item.records.map(\.id))
            if layout == .kanban {
                XCTAssertEqual(targets.columns.compactMap { $0 }, item.fields[1].choices.map(\.id))
                XCTAssertEqual(result.groups.map { $0.rows.count }, [1, 1, 1, 0])
                let field = try view.boardField(in: item.fields)
                XCTAssertEqual(field.choices.map(\.name), ["To do", "In progress", "Done"])
            }
        }
        XCTAssertThrowsError(try DocsCollectionPlacement.starter("   ", layout: .table))
        XCTAssertThrowsError(try DocsCollectionPlacement.starter("Test", layout: .table, items: " title "))
    }

    @MainActor
    func testInterruptedPlacementRestartsWithOneSharedPayload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "A🌊\nB")
        try store.saveDocument(note)
        let draft = try DocsCollectionPlacement.starter("Plans", layout: .gallery)
        let ticket = DocsCollectionPlacement(note: note.id, item: draft, view: try XCTUnwrap(draft.views.first))
        let staged = try await ticket.stage(draft, in: store, check: {})
        do {
            try await ticket.publish(in: store, revision: staged.revision, note: note.id) { _ in throw Interrupted.write }
            XCTFail("A failed note write must keep the recovery receipt")
        } catch Interrupted.write {}
        let restarted = VeritasLibraryStore(rootDirectory: root)
        let pending = try DocsCollectionPlacement.pending(in: restarted, note: note.id)
        XCTAssertEqual(pending, [ticket])
        XCTAssertTrue(try DocsCollectionPlacement.pending(in: restarted, note: UUID()).isEmpty)
        XCTAssertTrue(try restarted.loadDocument(id: note.id).collectionReferences.isEmpty)
        let broken = root.appendingPathComponent("DocsCollectionInsertions")
            .appendingPathComponent(note.id.uuidString).appendingPathComponent("damaged.json")
        try Data([0xff]).write(to: broken)
        XCTAssertThrowsError(try DocsCollectionPlacement.pending(in: restarted, note: note.id))
        var warnings = 0
        let readable = try DocsCollectionPlacement.pending(in: restarted, note: note.id) { warnings += 1 }
        XCTAssertEqual(warnings, 1)
        XCTAssertEqual(readable, [ticket])
        try FileManager.default.removeItem(at: broken)
        let recovered = try XCTUnwrap(readable.first)
        let owner = note.id
        try await recovered.publish(in: restarted, revision: staged.revision, note: owner) { receipt in
            try note.setCollectionReferences([receipt.reference(at: 3)])
            try restarted.saveDocument(note)
        }
        XCTAssertTrue(try DocsCollectionPlacement.pending(in: restarted, note: owner).isEmpty)
        let disk = try restarted.loadDocument(id: owner)
        XCTAssertEqual(disk.collectionReferences, [ticket.reference(at: 3)])
        let listing = try await restarted.collections.list()
        XCTAssertEqual(listing.count, 1)
        try note.setCollectionReferences([])
        try restarted.saveDocument(note)
        let retained = try await restarted.collections.load(id: staged.id)
        XCTAssertEqual(retained.revision, staged.revision)
    }

    @MainActor
    func testSharedRecordPageCopyAndViewRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let draft = try DocsCollectionPlacement.starter("Classes", layout: .table)
        let item = try await store.collections.create(draft)
        let view = try XCTUnwrap(item.views.first)
        let independent = try await store.collections.create(item.duplicate(named: "Copy"))
        var links = [CollectionReference]()
        for _ in 0..<2 {
            var note = VeritasDocument(layoutMode: .textDocument)
            let ticket = DocsCollectionPlacement(note: note.id, item: item, view: view)
            try note.setCollectionReferences([ticket.reference(at: 0)])
            try store.saveDocument(note)
            links.append(try XCTUnwrap(store.loadDocument(id: note.id).collectionReferences.first))
        }
        XCTAssertNotEqual(links[0].id, links[1].id)
        XCTAssertNotEqual(independent.id, item.id)
        XCTAssertNotEqual(independent.records.first?.id, item.records.first?.id)
        let key = CollectionPreview.Key(links[0])
        XCTAssertEqual(key, CollectionPreview.Key(links[1]))
        let initial = try CollectionPreview.sample(item, view: view, docs: true)
        let targets = try XCTUnwrap(initial.docs)
        XCTAssertEqual(targets.fields, item.fields.map(\.id))
        XCTAssertEqual(targets.recordIDs, item.records.map { Optional($0.id) })
        XCTAssertNil(try CollectionPreview.sample(item, view: view).docs)
        XCTAssertNil(try CollectionPreview.sample(item, view: view, forExport: true, docs: true).docs)
        let snapshot = try await CollectionTablePresentation.make(item, view: view, savedRecord: nil)
        let page = try XCTUnwrap(CollectionRecordPage(item: item, record: item.records[0], snapshot: snapshot))
        var row = page.initial
        row.values[item.fields[0].id] = .text("Geometry")
        let saved = try await CollectionEditingSession(item).committing(.changeRecord(row), to: store.collections)
        for link in links {
            let previews = try await CollectionPreview.load([.init(link)], from: store.collections, docs: true)
            guard case .available(let sample) = previews[key] else { return XCTFail("Missing shared rows") }
            XCTAssertEqual(sample.rows.first?.first, "Geometry")
            XCTAssertEqual(sample.docs?.revision, saved.item.revision)
        }
        let copy = try await store.collections.load(id: independent.id)
        XCTAssertTrue(copy.records[0].values.isEmpty)
        let trash = try await store.collections.trash(id: item.id, revision: saved.item.revision)
        let hidden = try await CollectionPreview.load([key], from: store.collections, docs: true)
        XCTAssertEqual(hidden[key], .trashed)
        var restored = try await store.collections.restore(id: item.id, revision: trash.revision)
        restored.views = [CollectionSavedView()]
        let replacement = try await store.collections.save(restored)
        let missing = try await CollectionPreview.load([key], from: store.collections, docs: true)
        XCTAssertEqual(missing[key], .missingView)
        var relinked = links[0]
        relinked.viewID = replacement.views[0].id
        let resolution = try await store.collections.resolve(relinked)
        XCTAssertEqual(resolution, .available)
    }

    @MainActor
    func testStaleNoteAndChangedRevisionNeverPublishOrDeleteSharedData() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let draft = try DocsCollectionPlacement.starter("Test", layout: .kanban)
        let ticket = DocsCollectionPlacement(note: UUID(), item: draft, view: try XCTUnwrap(draft.views.first))
        do {
            _ = try await ticket.stage(draft, in: store) { throw CollectionPlacementError.stale }
            XCTFail("Stale note accepted")
        } catch CollectionPlacementError.stale {}
        let empty = try await store.collections.list()
        XCTAssertTrue(empty.isEmpty)
        let saved = try await ticket.stage(draft, in: store, check: {})
        var edited = saved
        edited.name = "Other pane"
        let latest = try await store.collections.save(edited)
        do {
            try await ticket.publish(in: store, revision: saved.revision, note: ticket.noteID) { _ in XCTFail() }
            XCTFail("Stale Collection accepted")
        } catch DocsCollectionPlacement.SetupError.changed {}
        try ticket.forget(in: store)
        let retained = try await store.collections.load(id: saved.id)
        XCTAssertEqual(retained.revision, latest.revision)
    }
}
