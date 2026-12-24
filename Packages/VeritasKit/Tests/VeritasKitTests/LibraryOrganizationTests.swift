import XCTest
import DocumentModel

/// Backwards-compatibility and behaviour tests for the Library organization upgrade:
/// nested folders (`LibrarySubject.parentSubjectId`), anchored-vs-floating rich-text objects, and
/// global tag rename/merge/delete.
final class LibraryOrganizationTests: XCTestCase {
    // CL-03, CL-06, CL-09. Replaying a document snapshot cannot roll back shared data.
    func testCollectionSurvivesDuplicateSnapshotReplayAndNoteDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let field = CollectionField(name: "Title", kind: .text)
        var item = try await library.collections.create(VeritasCollection(name: "Library", fields: [field]))
        var note = VeritasDocument(title: "Original")
        let reference = CollectionReference(collectionID: item.id, viewID: item.views[0].id,
                                            placement: .at(Vec2(180, 280), in: note, size: .large))
        try note.setCollectionReferences([reference])
        try library.saveDocument(note)
        var copied = try library.loadDocument(id: note.id)
        copied.renewIdentityForCopy()
        try library.saveDocument(copied)
        let oldSnapshot = note
        try note.setCollectionReferences([])
        try library.saveDocument(note)
        item.records.append(CollectionRecord(values: [field.id: .text("Shared record only")]))
        let committed = try await library.collections.save(item)
        try library.saveDocument(oldSnapshot)
        let data = try Data(contentsOf: library.noteURL(for: note.id))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Shared record only"))
        XCTAssertEqual(try library.loadDocument(id: note.id).collectionReferences, [reference])
        try library.deleteDocumentPermanently(id: note.id)
        let other = try library.loadDocument(id: copied.id)
        let link = try XCTUnwrap(other.collectionReferences.first)
        XCTAssertNotEqual(link.id, reference.id)
        XCTAssertEqual(link.placement, reference.placement)
        XCTAssertEqual(link.position(in: other).rect(in: other), reference.position(in: note).rect(in: note))
        let status = try await library.collections.resolve(link)
        XCTAssertEqual(status, .available)
        try library.deleteDocumentPermanently(id: copied.id)
        let reopened = try await VeritasLibraryStore(rootDirectory: root).collections.load(id: item.id)
        XCTAssertEqual(reopened, committed)
    }

    func testDuplicateManifestIDsUseNewestChangeIncludingDeletion() {
        var original = NoteCardSummary(from: VeritasDocument(title: "First"))
        original.modifiedAt = Date(timeIntervalSince1970: 100)
        var deleted = original
        deleted.deletedAt = Date(timeIntervalSince1970: 200)
        var restored = original
        restored.title = "Restored"
        restored.modifiedAt = Date(timeIntervalSince1970: 300)
        XCTAssertEqual(NoteCardSummary.latestByID([deleted, original])[original.id], deleted)
        XCTAssertEqual(NoteCardSummary.latestByID([deleted, restored, original])[original.id], restored)
        XCTAssertEqual(NoteCardSummary.latestByID([restored, original, deleted]).count, 1)
    }


    // MARK: - Nested folders (backwards compatible)

    func testLegacySubjectWithoutParentDecodesAsTopLevel() throws {
        let json = """
        { "id": "\(UUID().uuidString)", "name": "Math", "colorHex": "#006FFF", "sortOrder": 0 }
        """
        let subject = try JSONDecoder().decode(LibrarySubject.self, from: Data(json.utf8))
        XCTAssertNil(subject.parentSubjectId)
        XCTAssertFalse(subject.isNested)
    }

    func testNestedSubjectRoundTrips() throws {
        let parentID = UUID()
        let subject = LibrarySubject(name: "Algebra", parentSubjectId: parentID, sortOrder: 2)
        let data = try JSONEncoder().encode(subject)
        let decoded = try JSONDecoder().decode(LibrarySubject.self, from: data)
        XCTAssertEqual(decoded.parentSubjectId, parentID)
        XCTAssertTrue(decoded.isNested)
    }

    func testLegacyManifestWithoutParentFieldDecodes() throws {
        // A flat pre-nesting manifest with no `parentSubjectId` key must still decode.
        let json = """
        {
          "dividers": [],
          "subjects": [
            { "id": "\(UUID().uuidString)", "name": "Welcome", "colorHex": "#D33157", "sortOrder": 0 }
          ],
          "summaries": [],
          "settings": {}
        }
        """
        let manifest = try JSONDecoder().decode(VeritasLibraryStore.LibraryManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.subjects.count, 1)
        XCTAssertNil(manifest.subjects[0].parentSubjectId)
    }

    // MARK: - Anchored vs. floating rich-text objects

    func testLegacyImageDecodesAsFloating() throws {
        let json = """
        { "id": "\(UUID().uuidString)", "assetFilename": "abc.jpg", "rect": { "x": 1, "y": 2, "width": 3, "height": 4 } }
        """
        let image = try JSONDecoder().decode(VeritasImageObject.self, from: Data(json.utf8))
        XCTAssertEqual(image.placement, .floating)
        XCTAssertNil(image.anchorCharIndex)
        XCTAssertFalse(image.isAnchored)
    }

    func testLegacyTableDecodesAsFloating() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "rect": { "x": 0, "y": 0, "width": 100, "height": 60 },
          "rows": 2,
          "columns": 2,
          "cells": [],
          "borderColor": { "r": 0.5, "g": 0.5, "b": 0.5, "a": 1 },
          "borderWidth": 1
        }
        """
        let table = try JSONDecoder().decode(VeritasTableObject.self, from: Data(json.utf8))
        XCTAssertEqual(table.placement, .floating)
        XCTAssertFalse(table.isAnchored)
    }

    func testAnchoredObjectsRoundTrip() throws {
        var image = VeritasImageObject(assetFilename: "a.png", rect: RectD(x: 0, y: 0, width: 100, height: 80))
        image.placement = .anchored
        image.anchorCharIndex = 7
        let decodedImage = try JSONDecoder().decode(VeritasImageObject.self, from: JSONEncoder().encode(image))
        XCTAssertTrue(decodedImage.isAnchored)
        XCTAssertEqual(decodedImage.anchorCharIndex, 7)

        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 100, height: 60))
        table.placement = .anchored
        table.anchorCharIndex = 3
        let decodedTable = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        XCTAssertTrue(decodedTable.isAnchored)
        XCTAssertEqual(decodedTable.anchorCharIndex, 3)
    }

    func testSanitizeClampsOutOfRangeAnchors() {
        var doc = VeritasDocument(title: "Doc", layoutMode: .textDocument)
        doc.richBodyPlainText = "short"
        var image = VeritasImageObject(assetFilename: "a.png", rect: RectD(x: 0, y: 0, width: 10, height: 10))
        image.placement = .anchored
        image.anchorCharIndex = 999
        doc.images = [image]

        doc.sanitizeCanvasElements()
        XCTAssertEqual(doc.images.first?.anchorCharIndex, 5)
    }

    // MARK: - Global tag rename / merge / delete

    func testRenameMergeAndDeleteTagsAcrossLibrary() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VeritasTagTests-\(UUID().uuidString)", isDirectory: true)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }

        var doc = VeritasDocument(title: "Tagged", layoutMode: .textDocument)
        doc.pages[0].tags = ["#exam", "#formula"]
        doc.pages[1].tags = ["#exam"]
        try store.saveDocument(doc)

        // Rename #exam -> #test everywhere.
        let renamed = store.renameLibraryTag(from: "#exam", to: "#test")
        XCTAssertEqual(renamed, 1)
        var reloaded = try store.loadDocument(id: doc.id)
        XCTAssertTrue(reloaded.pages[0].tags.contains("#test"))
        XCTAssertFalse(reloaded.pages[0].tags.contains("#exam"))
        XCTAssertTrue(reloaded.pages[1].tags.contains("#test"))

        // Merge #formula into #test -> one combined tag, no duplicates.
        let merged = store.renameLibraryTag(from: "#formula", to: "#test")
        XCTAssertEqual(merged, 1)
        reloaded = try store.loadDocument(id: doc.id)
        XCTAssertEqual(reloaded.pages[0].tags.filter { $0 == "#test" }.count, 1)
        XCTAssertFalse(reloaded.pages[0].tags.contains("#formula"))

        // Bulk delete #test.
        let deleted = store.deleteLibraryTags(["#test"])
        XCTAssertEqual(deleted, 1)
        reloaded = try store.loadDocument(id: doc.id)
        XCTAssertFalse(reloaded.pages[0].tags.contains("#test"))
        XCTAssertTrue(reloaded.pages[0].tags.isEmpty)
        XCTAssertTrue(reloaded.pages[1].tags.isEmpty)
    }
}
