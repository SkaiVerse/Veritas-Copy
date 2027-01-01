import XCTest
import Foundation
import DocumentModel
@testable import Veritas

final class DeepSeekPrivateBoardAssetTests: XCTestCase {
    private func makeStore() -> (VeritasLibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("veritas-private-board-\(UUID().uuidString)", isDirectory: true)
        return (VeritasLibraryStore(rootDirectory: root), root)
    }

    func testVerifiedImportRejectsCorruptDestinationAndKeepsExistingBytes() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data("sealed-board-preview".utf8)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "png")
        let destination = store.globalAssetURL(for: name)
        try FileManager.default.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
        let corrupt = Data("corrupt-preview".utf8)
        try corrupt.write(to: destination, options: .atomic)

        XCTAssertThrowsError(try DocsPrivateBoardStore.importVerifiedAssetData(
            bytes, fileExtension: "png", store: store)) { error in
            if let cocoa = error as? CocoaError {
                XCTAssertEqual(cocoa.code, .fileReadCorruptFile)
            } else {
                XCTFail("Expected CocoaError")
            }
        }
        XCTAssertEqual(try Data(contentsOf: destination), corrupt)

        let valid = Data("valid-board-preview".utf8)
        let verified = try DocsPrivateBoardStore.importVerifiedAssetData(
            valid, fileExtension: "png", store: store)
        XCTAssertEqual(verified, VeritasLibraryStore.deduplicatedAssetFilename(for: valid, fileExtension: "png"))
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: verified)), valid)
    }

    func testBoardCommitRejectsCorruptPreviewDestinationWithoutChangingParent() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try DocsPrivateBoardStore.stageNew(title: "Draft", store: store)
        let draft = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [entry]
        let preview = Data("new-preview-bytes".utf8)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: preview, fileExtension: "png")
        let destination = store.globalAssetURL(for: name)
        try FileManager.default.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
        let corrupt = Data("corrupt-preview".utf8)
        try corrupt.write(to: destination, options: .atomic)

        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(
            draft, entry: entry, expectedRevision: entry.revision, into: parent,
            store: store, previewData: preview)) { error in
            if let cocoa = error as? CocoaError {
                XCTAssertEqual(cocoa.code, .fileReadCorruptFile)
            } else {
                XCTFail("Expected CocoaError")
            }
        }
        XCTAssertEqual(parent.docsPrivateBoards ?? [], [entry])
        XCTAssertEqual(try Data(contentsOf: destination), corrupt)
        let reopened = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        XCTAssertEqual(reopened.title, draft.title)
    }
}
