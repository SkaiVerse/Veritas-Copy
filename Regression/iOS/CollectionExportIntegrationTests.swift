import XCTest
import PDFKit
import PencilKit
import UIKit
import DocumentModel
@testable import Veritas

final class CollectionExportIntegrationTests: XCTestCase {
    @MainActor
    func testCompleteRecordZipRefusesViewAndStaleRevisionAndCleansStaging() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let input = VeritasCollection(name: "Pages", records: [CollectionRecord(pageText: "Example")])
        let saved = try await library.collections.create(input)
        func prepare(_ all: Bool) async throws -> DocsDailyExport.Delivery {
            try await CollectionRecordArchive.prepare(item: saved, view: saved.views[0], complete: all,
                                                       includeProperties: true, store: library.collections)
        }
        do {
            _ = try await prepare(false)
            XCTFail("Saved view exposed complete files")
        } catch CollectionExportError.unavailable {}
        let batch = try await prepare(true)
        let url = try XCTUnwrap(batch.files.first)
        XCTAssertEqual(url.lastPathComponent, "Collection.zip")
        let data = try Data(contentsOf: url)
        XCTAssertNotNil(data.range(of: Data("Record-\(saved.records[0].id.uuidString)/Record.md".utf8)))
        batch.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        var changed = saved
        changed.name = "Changed"
        _ = try await library.collections.save(changed)
        do {
            _ = try await prepare(true)
            XCTFail("Stale export")
        } catch CollectionStoreError.staleRevision(_) {}
    }

    @MainActor
    func testRecordArchiveRejectsUnreadableMarkupInsteadOfExportingTheOriginal() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 8)).pngData { _ in }
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: image, fileExtension: "png")
        func stage(_ ink: Data) throws -> CollectionRecordArchive {
            let markup = VeritasLibraryStore.deduplicatedAssetFilename(for: ink, fileExtension: "pkdrawing")
            var row = CollectionRecord(pageText: "Photo")
            var doc = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: "Photo")
            doc.textBlocks = [TextBlock()]
            var photo = VeritasImageObject(assetFilename: name, rect: RectD(x: 0, y: 0, width: 10, height: 8))
            photo.markupFilename = markup
            doc.images = [photo]
            row.docsBody = try CollectionRecordBody(document: doc, assets: [name: image, markup: ink])
            let item = VeritasCollection(name: "Photos", records: [row])
            let pages = try CollectionExport(item, scope: .complete).markdownRecords(includeProperties: false)
            var archive = CollectionRecordArchive()
            try archive.append(row, markdown: pages[0])
            return archive
        }
        let archive = try stage(PKDrawing().dataRepresentation())
        XCTAssertEqual(archive.parts.count, 2)
        XCTAssertTrue(archive.parts[0].path.hasSuffix("assets/photo-1.png"))
        XCTAssertNotNil(UIImage(data: archive.parts[0].data))
        XCTAssertThrowsError(try stage(Data([0, 1, 2])))
    }

    @MainActor
    func testRecordArchiveUsesOnlyMatchingRecordAssetsAndStablePaths() throws {
        let bytes = Data([11, 12, 13])
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "m4a")
        var rows = [CollectionRecord]()
        for _ in 0..<2 {
            var row = CollectionRecord(pageText: "Same")
            var doc = VeritasDocument(id: row.id, layoutMode: .textDocument, richBodyPlainText: "Same")
            doc.textBlocks = [TextBlock()]
            doc.audioTracks = [.init(filename: name)]
            row.docsBody = try CollectionRecordBody(document: doc, assets: [name: bytes])
            rows.append(row)
        }
        let item = VeritasCollection(name: "Audio", records: rows)
        let files = try CollectionExport(item, scope: .complete).markdownRecords(includeProperties: true)
        var archive = CollectionRecordArchive()
        for (row, file) in zip(rows, files) { try archive.append(row, markdown: file) }
        XCTAssertEqual(Set(archive.parts.map(\.path)).count, 4)
        for row in rows {
            let prefix = "Record-\(row.id.uuidString)/"
            let page = try XCTUnwrap(archive.parts.first { $0.path == prefix + "Record.md" })
            XCTAssertTrue(String(decoding: page.data, as: UTF8.self).contains("](assets/audio-1.m4a)"))
            XCTAssertEqual(archive.parts.first { $0.path == prefix + "assets/audio-1.m4a" }?.data, bytes)
        }
        let body = try XCTUnwrap(rows.first?.docsBody)
        XCTAssertThrowsError(try CollectionRecordArchive.checked("other", in: body))
    }

    func testMarkdownBatchIsIndependentReadableAndScopedToItsStagingDirectories() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let field = CollectionField(name: "Title", kind: .text)
        let records = ["One", "Two"].map { CollectionRecord(values: [field.id: .text($0)], pageText: "Hidden") }
        let saved = try await library.collections.create(VeritasCollection(name: "Test", fields: [field], records: records))
        let batch = try await CollectionExportRenderer.recordFiles(item: saved, view: saved.views[0], complete: false,
                                                                    includeProperties: true, store: library.collections)
        defer { batch.discard() }
        XCTAssertEqual(batch.files.map(\.lastPathComponent), ["Record-0001.md", "Record-0002.md"])
        let texts = try batch.files.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertTrue(texts.allSatisfy { $0.hasPrefix("---\nproperties: ") && !$0.contains("Hidden") })
        batch.discard()
        XCTAssertTrue(batch.files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        let reopened = try await library.collections.load(id: saved.id)
        XCTAssertEqual(saved, reopened)
    }

    func testIndividualMarkdownRequiresAPublicAndCurrentCollection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let draft = VeritasLibraryStore(recordDraftDirectory: root.appendingPathComponent("Draft"))
        let field = CollectionField(name: "Topic", kind: .text)
        let value = CollectionRecord(values: [field.id: .text("Visible")], pageText: "Private")
        let input = VeritasCollection(name: "Items", fields: [field], records: [value])
        let item = try await library.collections.create(input)
        let copy = try await draft.collections.create(input)
        func render(_ item: VeritasCollection, store: CollectionStore) async throws -> [CollectionExport.MarkdownRecord] {
            try await CollectionExportRenderer.checkedRecords(item: item, view: item.views[0], complete: false,
                                                              includeProperties: true, store: store)
        }
        let records = try await render(item, store: library.collections)
        let text = String(decoding: try XCTUnwrap(records.first).data, as: UTF8.self)
        XCTAssertTrue(text.contains("Visible"))
        XCTAssertFalse(text.contains("Private"))
        do {
            _ = try await render(copy, store: draft.collections)
            XCTFail("Private record workspace produced files")
        } catch CollectionExportError.unavailable {}
        var changed = item
        changed.name = "Updated"
        _ = try await library.collections.save(changed)
        do {
            _ = try await render(item, store: library.collections)
            XCTFail("Stale export was accepted")
        } catch CollectionStoreError.staleRevision(_) {}
    }

    func testLongPDFAndExplicitTextPreviewOnly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let name = CollectionField(name: "Name", kind: .text)
        let record = CollectionRecord(values: [name.id: .text("VisibleSample")],
                                      pageText: String(repeating: "PrivateBody\n", count: 200))
        let item = try await library.collections.create(VeritasCollection(name: "Book", fields: [name], records: [record]))
        let full = try await CollectionExportRenderer.data(item: item, view: nil, format: .pdf)
        XCTAssertGreaterThan(try XCTUnwrap(PDFDocument(data: full)).pageCount, 1)
        let link = CollectionReference(collectionID: item.id, viewID: item.views[0].id, placement: .init(.text(2)))
        var note = VeritasDocument(layoutMode: .textDocument)
        note.richBodyPlainText = "😀After"
        try note.setCollectionReferences([link])
        let data = try await CollectionExportRenderer.noteData(note, links: [link], store: library,
                                                               matchTheme: true, format: .markdown)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("VisibleSample"))
        XCTAssertFalse(text.contains("PrivateBody"))
        XCTAssertEqual(note.richBodyPlainText, "😀After")
        let ordinary = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: note))
        XCTAssertFalse(String(decoding: ordinary, as: UTF8.self).contains("VisibleSample"))
        do {
            _ = try await CollectionExportRenderer.data(item: item, view: item.views[0].id, format: .json)
            XCTFail("Editable JSON must require complete scope")
        } catch CollectionExportError.unavailable {}
    }
}
