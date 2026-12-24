import XCTest
import PDFKit
import DocumentModel
@testable import Veritas

final class CollectionExportIntegrationTests: XCTestCase {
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
