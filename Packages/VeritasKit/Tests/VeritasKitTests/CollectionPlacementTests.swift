import XCTest
@testable import DocumentModel

final class CollectionPlacementTests: XCTestCase {
    private let collection = UUID(), view = UUID()
    private func reference(_ placement: CollectionPlacement? = nil) -> CollectionReference {
        CollectionReference(collectionID: collection, viewID: view, placement: placement)
    }

    // CL-62, CL-63, CL-70
    func testAllModesAndLegacyDuplication() throws {
        for mode in CanvasLayoutMode.allCases {
            var note = VeritasDocument(layoutMode: mode)
            let position = mode == .textDocument ? CollectionPlacement(.text(42)) : .at(Vec2(88, 100), in: note)
            let refs = [reference(position), reference()]
            try note.setCollectionReferences(refs)
            var copy = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(note))
            XCTAssertEqual(copy.collectionReferences, refs)
            XCTAssertNil(copy.collectionReferences[1].placement)
            let fallback = copy.collectionReferences[1].position(in: copy)
            if mode == .textDocument {
                XCTAssertEqual(fallback.textIndex, 0)
                XCTAssertEqual(position.textIndex, 42)
            } else {
                XCTAssertNotNil(fallback.rect(in: copy))
            }
            copy.renewIdentityForCopy()
            XCTAssertNotEqual(copy.id, note.id)
            for (old, new) in zip(refs, copy.collectionReferences) {
                XCTAssertNotEqual(old.id, new.id)
                XCTAssertEqual(old.placement, new.placement)
                XCTAssertEqual(new.collectionID, collection)
                XCTAssertEqual(new.viewID, view)
            }
        }
    }

    // CL-64
    func testPageReorderRemovalAndBounds() throws {
        for mode in [CanvasLayoutMode.singlePage, .seamless] {
            let first = VeritasPage(index: 0, width: 400, height: 500)
            let second = VeritasPage(index: 1, width: 300, height: 400)
            var note = VeritasDocument(layoutMode: mode, pages: [first,second])
            let placed = CollectionPlacement.at(Vec2(297, 892), in: note, size: .large)
            let original = try XCTUnwrap(placed.rect(in: note))
            XCTAssertEqual(original.maxX, 300)
            XCTAssertEqual(original.maxY, 900)
            note.pages.swapAt(0,1)
            XCTAssertEqual(placed.rect(in: note)?.maxY, 400)
            note.pages.removeFirst()
            XCTAssertNil(placed.rect(in: note))
            note.pages.append(second)
            XCTAssertEqual(placed.rect(in: note), original)
        }
    }

    // CL-65, CL-66, CL-68
    func testCompareBeforePlacementChange() throws {
        var note = VeritasDocument(layoutMode: .whiteboard)
        let initial = reference(.at(Vec2(-540, -90), in: note))
        let other = reference()
        let insert = CollectionPlacementChange(noteID: note.id, original: nil, replacement: initial)
        try note.setCollectionReferences(try XCTUnwrap(insert.updatedReferences(in: note)))
        XCTAssertThrowsError(try insert.updatedReferences(in: note))
        XCTAssertThrowsError(try insert.updatedReferences(in: VeritasDocument()))
        try note.setCollectionReferences([initial, other])
        var edited = initial
        edited.placement?.size = .large
        edited.viewID = UUID()
        let change = CollectionPlacementChange(noteID: note.id, original: initial, replacement: edited)
        let undo = note
        try note.setCollectionReferences(try XCTUnwrap(change.updatedReferences(in: note)))
        XCTAssertEqual(note.collectionReferences, [edited, other])
        XCTAssertEqual(edited.position(in: note).rect(in: note)?.midX, -540)
        XCTAssertEqual(edited.position(in: note).rect(in: note)?.height, CollectionPlacement.Size.large.height)
        XCTAssertThrowsError(try change.updatedReferences(in: note))
        XCTAssertThrowsError(try CollectionPlacementChange(noteID: note.id, original: edited, replacement: other).updatedReferences(in: note))
        let remove = CollectionPlacementChange(noteID: note.id, original: edited, replacement: nil)
        try note.setCollectionReferences(try XCTUnwrap(remove.updatedReferences(in: note)))
        XCTAssertEqual(note.collectionReferences, [other])
        XCTAssertEqual(undo.collectionReferences, [initial,other])
        XCTAssertThrowsError(try note.setCollectionReferences([reference(.init(.text(-1)))]))
        XCTAssertThrowsError(try note.setCollectionReferences([reference(.init(.canvas(Vec2(.infinity, 0))))]))
        XCTAssertEqual(note.collectionReferences, [other])
    }

    // CL-67, CL-69
    func testCommittedChangeNotificationAndRestore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CollectionStore(libraryRoot: root)
        let key = collection
        let published = expectation(description: "Published creation and backup restore")
        published.expectedFulfillmentCount = 2
        let token = NotificationCenter.default.addObserver(forName: CollectionStore.didChange, object: nil, queue: nil) { event in
            if event.object as? UUID == key { published.fulfill() }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let item = try await store.create(.init(id: key, name: "Shared"))
        _ = try await store.save(item)
        let files = try store.legacyBackupFiles()
        XCTAssertEqual(store.restoreLegacyBackupFiles(files, policy: .overwriteLocal).restored, 1)
        await fulfillment(of: [published], timeout: 5)
        let restored = try await store.load(id: key)
        XCTAssertNotEqual(restored.revision, item.revision)
    }
}
