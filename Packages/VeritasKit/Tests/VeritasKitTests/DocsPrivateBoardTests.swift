import XCTest
import Foundation
@testable import DocumentModel

final class DocsPrivateBoardTests: XCTestCase {
    func testManifestRoundTripAndLegacyDecodeRemainCompatible() throws {
        // Legacy note without R4 fields decodes with nil manifest and nil private flag.
        let legacy = VeritasDocument(title: "Legacy", layoutMode: .textDocument, richBodyPlainText: "Body")
        let legacyData = try JSONEncoder().encode(legacy)
        let decodedLegacy = try JSONDecoder().decode(VeritasDocument.self, from: legacyData)
        XCTAssertNil(decodedLegacy.docsPrivateBoards)
        XCTAssertNil(decodedLegacy.isPrivateDocBoard)

        // New private board manifest round-trips cleanly.
        var doc = VeritasDocument(title: "Parent", layoutMode: .textDocument, richBodyPlainText: "Canvas")
        let entry = DocsPrivateBoard(
            title: "Architecture",
            schemaVersion: DocsPrivateBoard.currentSchemaVersion,
            revision: 2,
            payloadFilename: "payload123.json",
            previewFilename: "preview456.png",
            assetRefs: [.init(assetFilename: "nested789.png")]
        )
        doc.docsPrivateBoards = [entry]
        let encoded = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: encoded)
        XCTAssertEqual(decoded.docsPrivateBoards, [entry])
        XCTAssertEqual(decoded.docsPrivateBoards?.first?.allAssetFilenames, [
            "payload123.json", "preview456.png", "nested789.png"
        ])
    }

    func testOwnershipRequiresExplicitManifestEntryAndNeverGuessesByTitle() {
        let privateID = UUID()
        let standaloneID = UUID()
        var doc = VeritasDocument(title: "Same Title", layoutMode: .textDocument)
        doc.docsPrivateBoards = [
            DocsPrivateBoard(id: privateID, title: "Same Title", payloadFilename: "p.json")
        ]
        XCTAssertTrue(DocsPrivateBoardRules.isPrivate(id: privateID, in: doc))
        XCTAssertFalse(DocsPrivateBoardRules.isPrivate(id: standaloneID, in: doc))
        XCTAssertNotNil(DocsPrivateBoardRules.entry(for: privateID, in: doc))
        XCTAssertNil(DocsPrivateBoardRules.entry(for: standaloneID, in: doc))
    }

    func testValidateManifestRejectsDuplicatesUnsupportedSchemaAndEmptyPayload() {
        let sharedID = UUID()
        var dup = VeritasDocument(title: "Dup", layoutMode: .textDocument)
        dup.docsPrivateBoards = [
            DocsPrivateBoard(id: sharedID, title: "A", payloadFilename: "a.json"),
            DocsPrivateBoard(id: sharedID, title: "B", payloadFilename: "b.json"),
        ]
        XCTAssertThrowsError(try DocsPrivateBoardRules.validateManifest(in: dup))

        var future = VeritasDocument(title: "Future", layoutMode: .textDocument)
        future.docsPrivateBoards = [
            DocsPrivateBoard(title: "F", schemaVersion: DocsPrivateBoard.currentSchemaVersion + 1, payloadFilename: "f.json")
        ]
        XCTAssertThrowsError(try DocsPrivateBoardRules.validateManifest(in: future))
        XCTAssertEqual(future.docsPrivateBoards?.first?.isSupportedSchema, false)

        var missing = VeritasDocument(title: "Missing", layoutMode: .textDocument)
        missing.docsPrivateBoards = [
            DocsPrivateBoard(title: "M", payloadFilename: "")
        ]
        XCTAssertThrowsError(try DocsPrivateBoardRules.validateManifest(in: missing))
    }

    func testRemappingCopiesAssignsFreshIDsAndPreservesStandaloneLinks() throws {
        let privateID = UUID()
        let standaloneID = UUID()
        var original = VeritasDocument(title: "Doc", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        original.docsPrivateBoards = [
            DocsPrivateBoard(
                id: privateID,
                title: "Private",
                revision: 4,
                payloadFilename: "sha_payload.json",
                previewFilename: "sha_preview.png",
                assetRefs: [.init(assetFilename: "sha_img.png")]
            )
        ]
        original.textBlocks = [
            TextBlock(content: .whiteboard(privateID)),
            TextBlock(content: .whiteboard(standaloneID)),
        ]

        let copy = DocsPrivateBoardRules.remappingCopies(in: original)
        let copiedEntry = try XCTUnwrap(copy.docsPrivateBoards?.first)
        XCTAssertNotEqual(copiedEntry.id, privateID)
        XCTAssertEqual(copiedEntry.revision, 1)
        XCTAssertEqual(copiedEntry.payloadFilename, "sha_payload.json")
        XCTAssertEqual(copiedEntry.previewFilename, "sha_preview.png")
        XCTAssertEqual(copiedEntry.assetRefs, [.init(assetFilename: "sha_img.png")])
        XCTAssertEqual(copy.textBlocks?[0].content, .whiteboard(copiedEntry.id))
        // Deliberate external link to standalone Library board remains unchanged.
        XCTAssertEqual(copy.textBlocks?[1].content, .whiteboard(standaloneID))
    }

    func testMakeInitialBoardMarksPrivateAndClearsSubject() {
        let board = DocsPrivateBoardRules.makeInitialBoard(title: "  My Sketchboard  ")
        XCTAssertEqual(board.title, "My Sketchboard")
        XCTAssertEqual(board.isPrivateDocBoard, true)
        XCTAssertNil(board.subjectId)
        XCTAssertEqual(board.layoutMode, .whiteboard)
        XCTAssertEqual(board.paperSize, .whiteboard)

        let blankTitle = DocsPrivateBoardRules.makeInitialBoard(title: "   ")
        XCTAssertEqual(blankTitle.title, "Whiteboard")
    }
}
