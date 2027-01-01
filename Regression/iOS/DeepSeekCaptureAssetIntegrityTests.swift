import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekCaptureAssetIntegrityTests: XCTestCase {
    private func makeImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 16)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 16))
        }
    }

    func testImageCaptureRejectsCorruptStoredAssetAndRetriesAfterRestore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let page = TextBlock(kind: .page)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page")
        note.textBlocks = [page]
        try store.saveDocument(note)
        let image = makeImage()
        let prepared = try XCTUnwrap(PDFAndExportManager.preparedImageAssetData(from: image))
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: prepared.data,
                                                               fileExtension: prepared.fileExtension)
        let destination = store.globalAssetURL(for: name)
        let corrupt = Data([0, 1, 2, 3])
        try corrupt.write(to: destination, options: .atomic)
        let before = note
        let snapshot = try DocsCapture.snapshot(note)
        let draft = DocsCapture(kind: .image, photo: image)
        XCTAssertThrowsError(try draft.append(to: note, snapshot: snapshot, page: page.id, store: store)) { error in
            guard let captureError = error as? TextBlockError, case .cannotSave = captureError else {
                return XCTFail("Expected fail-closed capture error, got \(error)")
            }
        }
        XCTAssertEqual(note, before)
        XCTAssertEqual(try Data(contentsOf: destination), corrupt)
        try prepared.data.write(to: destination, options: .atomic)
        let retried = try draft.append(to: note, snapshot: snapshot, page: page.id, store: store)
        XCTAssertEqual(retried.note.images.first?.assetFilename, name)
        XCTAssertEqual(try Data(contentsOf: destination), prepared.data)
        try store.saveDocument(retried.note)
        let reopened = try store.loadDocument(id: note.id)
        XCTAssertEqual(reopened.images.first?.assetFilename, name)
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: name)), prepared.data)
    }

    func testIdenticalTitledRecordsKeepTracksRequestsAndFailedImportsIsolated() throws {
        let recordA = CollectionRecord(pageText: "Same")
        let recordB = CollectionRecord(pageText: "Same")
        let a = try DocsRecordSession(recordA)
        let b = try DocsRecordSession(recordB)
        XCTAssertNotEqual(a.initial.id, b.initial.id)
        XCTAssertNotEqual(a.store.rootDirectory, b.store.rootDirectory)
        a.flush = { true }
        b.flush = { true }
        let stale = a.beginCaptureRequest()
        let current = a.beginCaptureRequest()
        XCTAssertFalse(a.takeCaptureRequest(stale))
        XCTAssertFalse(b.takeCaptureRequest(current))
        XCTAssertTrue(a.takeCaptureRequest(current))
        XCTAssertFalse(a.takeCaptureRequest(current))
        let superseded = a.beginCaptureRequest()
        let cancelled = a.beginCaptureRequest()
        a.cancelCaptureRequest()
        XCTAssertFalse(a.takeCaptureRequest(cancelled))
        XCTAssertFalse(a.takeCaptureRequest(superseded))
        let retry = a.beginCaptureRequest()
        XCTAssertTrue(a.takeCaptureRequest(retry))
        XCTAssertFalse(a.takeCaptureRequest(retry))

        let bytes = Data([7, 6, 5, 4])
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "m4a")
        let corrupt = Data([1, 2])
        let destination = a.store.globalAssetURL(for: name)
        try corrupt.write(to: destination, options: .atomic)
        let trackA = VeritasAudioTrack(filename: "Recording_same.m4a", durationSeconds: 1.2)
        XCTAssertThrowsError(try a.importRecording(trackA, bytes: bytes)) { error in
            guard let recordError = error as? TextBlockError, case .cannotSave = recordError else {
                return XCTFail("Expected fail-closed import error, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: destination), corrupt)
        try bytes.write(to: destination, options: .atomic)
        let savedA = try a.importRecording(trackA, bytes: bytes)
        let trackB = VeritasAudioTrack(filename: "Recording_same.m4a", durationSeconds: 1.2)
        let savedB = try b.importRecording(trackB, bytes: bytes)
        XCTAssertEqual(savedA.filename, name)
        XCTAssertEqual(savedB.filename, name)
        XCTAssertNotEqual(savedA.id, savedB.id)
        XCTAssertNotEqual(a.store.globalAssetURL(for: name), b.store.globalAssetURL(for: name))
        a.document.audioTracks = [savedA]
        b.document.audioTracks = [savedB]
        let bodyA = try DocsRecordSession.snapshot(a.document, store: a.store)
        let bodyB = try DocsRecordSession.snapshot(b.document, store: b.store)
        XCTAssertEqual(bodyA.assets, [name: bytes])
        XCTAssertEqual(bodyB.assets, [name: bytes])
        XCTAssertEqual(bodyA.document.audioTracks.map(\.id), [savedA.id])
        XCTAssertEqual(bodyB.document.audioTracks.map(\.id), [savedB.id])
        var savedRecord = recordA
        savedRecord.docsBody = bodyA
        let reopened = try DocsRecordSession(JSONDecoder().decode(CollectionRecord.self,
                                                                 from: JSONEncoder().encode(savedRecord)))
        XCTAssertEqual(reopened.document.audioTracks.map(\.id), [savedA.id])
        let file = PDFAndExportManager.resolveAssetURL(filename: savedA.filename,
            assetDirectory: reopened.store.assetDirectory(for: recordA.id))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
