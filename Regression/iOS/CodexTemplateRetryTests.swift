import XCTest
import DocumentModel
@testable import Veritas

final class CodexTemplateRetryTests: XCTestCase {
    func testMissingSourceIsStaleButMissingAssetIsNot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var document = VeritasDocument(title: "Missing image", layoutMode: .textDocument, richBodyPlainText: "Line")
        document.isContentTemplate = true
        document.images = [VeritasImageObject(assetFilename: "missing.png",
                                              rect: RectD(x: 1, y: 1, width: 20, height: 20))]
        try store.saveDocument(document)
        let sample = try await TextNoteLibrary.preview(document.id, store: store)
        do {
            _ = try await TextNoteLibrary.template(document.id, store: store, expected: sample)
            XCTFail("Expected the missing image to prevent insertion")
        } catch let failure as CocoaError {
            XCTAssertEqual(failure.code, .fileNoSuchFile)
        }
        try FileManager.default.removeItem(at: store.noteURL(for: document.id))
        do {
            _ = try await TextNoteLibrary.template(document.id, store: store, expected: sample)
            XCTFail("A deleted source cannot be reused")
        } catch TextBlockError.stale {
            // This is the signal that returns the user to the refreshed gallery.
        }
    }
}
