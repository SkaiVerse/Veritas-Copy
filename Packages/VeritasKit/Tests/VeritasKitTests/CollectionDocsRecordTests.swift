import XCTest
@testable import DocumentModel

final class CollectionDocsRecordTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testRecordCollectionsValidatePlacementAndRestoreTheCompleteTree() async throws {
        var row = CollectionRecord(pageText: "Body")
        var note = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: "Body")
        note.textBlocks = [TextBlock()]
        let child = VeritasCollection(name: "Child", records: [CollectionRecord(pageText: "Leaf")])
        let ref = CollectionReference(collectionID: child.id, viewID: child.views[0].id, placement: .init(.text(0)))
        try note.setCollectionReferences([ref])
        XCTAssertThrowsError(try CollectionRecordBody(document: note, assets: [:]))
        XCTAssertThrowsError(try CollectionRecordBody(document: note, assets: [:], collections: [child, child]))
        var missing = child
        missing.views = [CollectionSavedView()]
        XCTAssertThrowsError(try CollectionRecordBody(document: note, assets: [:], collections: [missing]))
        row.docsBody = try CollectionRecordBody(document: note, assets: [:], collections: [child])
        XCTAssertEqual(row.docsBody?.version, 2)
        let parent = VeritasCollection(name: "Parent", records: [row])
        let bytes = try JSONEncoder().encode(parent)
        XCTAssertTrue(try store.mergeBackupFile(named: parent.id.uuidString + ".collection.json", data: bytes, policy: .keepLocal))
        let restored = try await store.load(id: parent.id)
        XCTAssertEqual(restored.records, [row])
        let copy = try restored.duplicate(named: "Copy")
        XCTAssertEqual(copy.records.first?.docsBody?.collections, [child])
        let resolution = try await store.resolve(ref)
        XCTAssertEqual(resolution, .missingCollection)
    }

    func testNestedRecordDepthAndFalseBodyVersionsFailClosed() throws {
        func wrap(_ child: VeritasCollection?) throws -> VeritasCollection {
            var row = CollectionRecord(pageText: "Row")
            var doc = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: "Row")
            doc.textBlocks = [TextBlock()]
            if let child {
                try doc.setCollectionReferences([.init(collectionID: child.id, viewID: child.views[0].id,
                                                       placement: .init(.text(0)))])
            }
            row.docsBody = try CollectionRecordBody(document: doc, assets: [:], collections: child.map { [$0] } ?? [])
            return VeritasCollection(name: "Level", records: [row])
        }
        var tree = try wrap(nil)
        let leaf = try XCTUnwrap(tree.records.first?.docsBody)
        XCTAssertEqual(leaf.version, 1)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(leaf)) as? [String: Any])
        object["version"] = 2
        XCTAssertThrowsError(try JSONDecoder().decode(CollectionRecordBody.self, from: JSONSerialization.data(withJSONObject: object)))
        for _ in 1..<CollectionRecordBody.maximumDepth { tree = try wrap(tree) }
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: JSONEncoder().encode(tree)), tree)
        XCTAssertThrowsError(try wrap(tree))
    }

    func testCopiedBodyRedirectsLocalRTFLinksWithoutChangingVisibleStrings() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Target")
        let block = TextBlock()
        note.textBlocks = [block]
        let original = TextBlockAddress(noteID: note.id, blockID: block.id).url.absoluteString
        note.richBodyRTFData = Data("HYPERLINK \"\(original)\" \(original)".utf8)
        let body = try CollectionRecordBody(document: note, assets: [:])
        let copy = body.duplicate(owner: UUID()).document
        let target = try XCTUnwrap(copy.textBlocks?.first?.id)
        let destination = TextBlockAddress(noteID: copy.id, blockID: target).url.absoluteString
        XCTAssertEqual(copy.richBodyRTFData, Data("HYPERLINK \"\(destination)\" \(original)".utf8))
    }

    func testRichBodyBackupRequiresTheMatchingRecordProjectionAndAssetBytes() async throws {
        var row = CollectionRecord(pageText: "Parent\n🪴 العربية")
        var note = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: try XCTUnwrap(row.pageText))
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1)]
        note.textBlocks = blocks
        let bytes = Data([1, 2, 3])
        let filename = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "drawing")
        note.docsSketches = [DocsSketchObject(drawingFilename: filename, blockID: blocks[1].id)]
        XCTAssertThrowsError(try CollectionRecordBody(document: note, assets: [:]))
        XCTAssertThrowsError(try CollectionRecordBody(document: note, assets: [filename: Data([4])]))
        row.docsBody = try CollectionRecordBody(document: note, assets: [filename: bytes])
        let item = VeritasCollection(name: "Portable", records: [row])
        XCTAssertEqual(item.schemaVersion, 6)
        let data = try JSONEncoder().encode(item)
        let file = item.id.uuidString + ".collection.json"
        XCTAssertTrue(try store.mergeBackupFile(named: file, data: data, policy: .keepLocal))
        let restored = try await store.load(id: item.id)
        XCTAssertEqual(restored.records, item.records)
        let complete = try CollectionExport(restored, scope: .complete)
        XCTAssertEqual(complete.rows.first?.last, "## Parent\n🪴 العربية")
        var future = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var records = try XCTUnwrap(future["records"] as? [[String: Any]])
        var body = try XCTUnwrap(records[0]["docsBody"] as? [String: Any])
        body["version"] = 3
        records[0]["docsBody"] = body
        future["records"] = records
        let newer = try JSONSerialization.data(withJSONObject: future)
        XCTAssertThrowsError(try store.mergeBackupFile(named: file, data: newer, policy: .keepNewer))
        let copy = try restored.duplicate(named: "Independent")
        let copied = try XCTUnwrap(copy.records[0].docsBody)
        XCTAssertEqual(copied.document.id, copy.records[0].id)
        XCTAssertNotEqual(copied.document.textBlocks?.first?.id, blocks[0].id)
        XCTAssertEqual(copied.document.docsSketches?.first?.blockID, copied.document.textBlocks?.last?.id)
        var stale = restored
        stale.records[0].pageText = "Would lose the body"
        XCTAssertThrowsError(try stale.validate())
        var invalid = note
        invalid.textBlocks = [blocks[0], blocks[0]]
        XCTAssertThrowsError(try CollectionRecordBody(document: invalid, assets: [filename: bytes]))
        let corrupt = try JSONEncoder().encode(stale)
        XCTAssertThrowsError(try store.mergeBackupFile(named: file, data: corrupt, policy: .keepNewer))
        let stillThere = try await store.load(id: item.id)
        XCTAssertEqual(stillThere, restored)
    }

    func testCompoundEditAndInterruptedWriteKeepOneHistoryStep() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let row = CollectionRecord()
        let item = try await store.create(VeritasCollection(name: "Drafts", fields: [title], records: [row]))
        XCTAssertEqual(item.schemaVersion, 1)
        let session = CollectionEditingSession(item)
        var phone = CollectionField(name: "Contact", kind: .text)
        phone.docsFormat = .phone
        phone.docsIcon = "phone"
        var email = CollectionField(name: "Contacts", kind: .text)
        email.docsFormat = .email
        var option = CollectionChoice(name: "Blue")
        option.docsColor = 4
        let choices = CollectionField(name: "Tags", kind: .multipleChoice, choices: [option, .init(name: "Green")])
        var edited = row
        edited.values[phone.id] = .text("0012 345")
        edited.values[email.id] = .text("name@example.org")
        edited.values[choices.id] = .multipleChoice(choices.choices.map(\.id))
        edited.pageText = "Standalone\nbody"
        let command = CollectionEdit.docsPage(edited, isNew: false, fields: [title, phone, email, choices])
        let interrupted = CollectionStore(libraryRoot: root, writeAtomically: { _, _ in throw CocoaError(.fileWriteUnknown) })
        do {
            _ = try await session.committing(command, to: interrupted)
            XCTFail("Interrupted write succeeded")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteUnknown) }
        let untouched = try await store.load(id: item.id)
        XCTAssertEqual(untouched, item)
        let saved = try await session.committing(command, to: store)
        XCTAssertEqual(saved.item.schemaVersion, 5)
        XCTAssertEqual(saved.item.records, [edited])
        let index = CollectionSearchIndex(store: store)
        for term in ["0012 345", "Standalone", "name@example.org"] {
            let hits = try await index.search(term)
            XCTAssertEqual(hits.hits.compactMap(\.recordID), [row.id])
        }
        let restored = try await saved.committing(.undo, to: store)
        XCTAssertEqual(restored.item.fields, [title])
        XCTAssertEqual(restored.item.records, [row])
        XCTAssertFalse(restored.canUndo)
        let replay = try await restored.committing(.redo, to: store)
        XCTAssertEqual(replay.item.fields, saved.item.fields)
        XCTAssertEqual(replay.item.records, [edited])
        let copy = try replay.item.duplicate(named: "Copy")
        XCTAssertEqual(copy.fields[1].docsFormat, .phone)
        XCTAssertEqual(copy.fields[1].docsIcon, "phone")
        XCTAssertEqual(copy.fields[3].choices.first?.docsColor, 4)
        XCTAssertNotEqual(copy.fields[3].choices.first?.id, option.id)
        do {
            _ = try await session.committing(command, to: store)
            XCTFail("Stale edit replaced newer data")
        } catch CollectionStoreError.staleRevision {}
    }

    func testDirectedCycleMissingTargetAndNewSelfReference() async throws {
        let field = CollectionField(name: "Links", kind: .relation)
        var item = VeritasCollection(name: "Links", fields: [field])
        var a = CollectionRecord(), b = CollectionRecord()
        let missing = CollectionRelation(collectionID: UUID(), recordID: UUID())
        let first = CollectionRelation(collectionID: item.id, recordID: a.id)
        let second = CollectionRelation(collectionID: item.id, recordID: b.id)
        a.values[field.id] = .relation([first, second, missing])
        b.values[field.id] = .relation([first])
        item.records = [a, b]
        let stored = try await store.create(item)
        a.pageText = "Preserve unresolved links"
        let session = try await CollectionEditingSession(stored).committing(
            .docsPage(a, isNew: false, fields: [field]), to: store)
        XCTAssertEqual(session.item.records, [a, b])
        var fresh = CollectionRecord()
        fresh.values[field.id] = .relation([.init(collectionID: item.id, recordID: fresh.id), second])
        let inserted = try await session.committing(.docsPage(fresh, isNew: true, fields: [field]), to: store)
        XCTAssertEqual(inserted.item.records.last, fresh)
        fresh.values[field.id] = .relation([missing])
        do {
            _ = try await inserted.committing(.docsPage(fresh, isNew: false, fields: [field]), to: store)
            XCTFail("New unresolved link accepted")
        } catch CollectionLinkError.unavailable {}
    }

    func testRemoveGroupingFieldAndUndoRestoresBoard() async throws {
        let field = CollectionField(name: "Status", kind: .singleChoice, choices: [.init(name: "Ready")])
        var board = CollectionSavedView(name: "Board", layout: .kanban)
        board.configuration.grouping = CollectionSort(field.id)
        let row = CollectionRecord(values: [field.id: .singleChoice(field.choices[0].id)])
        let item = try await store.create(VeritasCollection(name: "Test", fields: [field], records: [row],
                                                             views: [.init(), board]))
        var updated = row
        updated.values[field.id] = nil
        let result = try await CollectionEditingSession(item).committing(.docsPage(updated, isNew: false, fields: []), to: store)
        XCTAssertEqual(result.item.views[1].layout, .table)
        XCTAssertFalse(result.item.views[1].configuration.references(field.id))
        let restored = try await result.committing(.undo, to: store)
        XCTAssertEqual(restored.item.views, item.views)
        XCTAssertEqual(restored.item.records, item.records)
    }

    func testLegacyAndInvalidPresentation() throws {
        var field = CollectionField(name: "Phone", kind: .number)
        field.docsFormat = .phone
        var item = VeritasCollection(name: "Contacts", fields: [field])
        XCTAssertThrowsError(try item.validate())
        item.fields[0].kind = .text
        let bytes = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: bytes), item)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object["schemaVersion"] = 4
        XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: JSONSerialization.data(withJSONObject: object)))
        item.fields[0].docsFormat = nil
        XCTAssertEqual(item.schemaVersion, 1)
        item.records = [CollectionRecord()]
        item.records[0].docsCoverJPEG = Data(repeating: 1, count: CollectionRecord.coverLimit + 1)
        XCTAssertThrowsError(try item.validate())
    }
}
