import XCTest
import UIKit
import ImageIO
import DocumentModel
@testable import Veritas

final class DeepSeekRecordCoverOwnershipTests: XCTestCase {
    @MainActor
    func testDraftCoverAssetStaysInRecordWorkspaceAndNotLibraryRoot() throws {
        let libraryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("veritas-cover-library-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: libraryRoot) }
        let library = VeritasLibraryStore(rootDirectory: libraryRoot)
        let row = CollectionRecord(pageText: "Cover page")
        let session = try DocsRecordSession(row)
        let context = DocsRecordContext(store: library, summaries: [])

        let draftStore = DocsRecordPage.coverAssetStore(session: session, context: context)
        XCTAssertEqual(draftStore.rootDirectory, session.store.rootDirectory)
        XCTAssertEqual(DocsRecordPage.coverAssetStore(session: nil, context: context).rootDirectory,
                       library.rootDirectory)

        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 45)).image { renderer in
            UIColor.systemTeal.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 80, height: 45))
        }
        let png = try XCTUnwrap(image.pngData())
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let cover = try DocsCoverImage.prepare(source, store: draftStore)
        XCTAssertLessThanOrEqual(cover.count, CollectionRecord.coverLimit)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: cover, fileExtension: "jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.store.globalAssetURL(for: name).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.globalAssetURL(for: name).path))

        var recorded = row
        recorded.docsCoverJPEG = cover
        let decoded = try JSONDecoder().decode(CollectionRecord.self,
                                               from: JSONEncoder().encode(recorded))
        XCTAssertEqual(decoded.docsCoverJPEG, cover)
        XCTAssertNil(decoded.docsBody)
        let reopened = try DocsRecordSession(recorded)
        XCTAssertEqual(reopened.document.richBodyPlainText, "Cover page")
        XCTAssertFalse(reopened.dirty)
    }
}
