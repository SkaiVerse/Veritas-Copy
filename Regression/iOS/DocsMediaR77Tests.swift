import XCTest
import CoreGraphics
import DocumentModel
@testable import Veritas

final class DocsMediaR77Tests: XCTestCase {
    func testR77SameAssetIndependentPlacementsStackNarrowAndProtectLockedPeer() {
        let group = UUID()
        var first = VeritasImageObject(assetFilename: "shared.jpg", rect: RectD(x: 0, y: 0, width: 200, height: 150))
        first.placement = .anchored
        first.anchorCharIndex = 0
        first.groupID = group
        var second = VeritasImageObject(assetFilename: "shared.jpg", rect: RectD(x: 0, y: 0, width: 200, height: 150))
        second.placement = .anchored
        second.anchorCharIndex = 0
        second.groupID = group
        second.isLocked = true

        // Wide pane pairs them into two lanes; narrow pane (<300 pt) stacks them cleanly.
        let wide = DocsPhotoRows([first, second], width: 480, captions: [:])
        XCTAssertEqual(wide.slots.count, 2)
        XCTAssertEqual(wide.slots[second.id]?.leader, first.id)

        let narrow = DocsPhotoRows([first, second], width: 260, captions: [:])
        XCTAssertTrue(narrow.slots.isEmpty)

        // Separating the unlocked placement leaves the locked peer's groupID untouched.
        let separated = DocsPhotoRows.edit(.separate, id: first.id, images: [first, second],
                                           visible: Set([first.id, second.id]))
        XCTAssertNil(separated?[0].groupID)
        XCTAssertEqual(separated?[1].groupID, group)
    }

    func testR77MetadataFetchRejectsNonWebSchemes() async {
        let fileURL = URL(fileURLWithPath: "/etc/passwd")
        do {
            _ = try await DocsMetadataFetcher.fetch(url: fileURL)
            XCTFail("Expected unsupportedURL for file:// scheme")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .unsupportedURL)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testR77PrivateAndStandaloneSameTitleBoardsStayDistinctOnDuplicate() {
        let privateBoard = DocsPrivateBoard(title: "Diagram", payloadFilename: "priv.json")
        let standaloneID = UUID()
        var doc = VeritasDocument(title: "Spec", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        doc.docsPrivateBoards = [privateBoard]
        doc.textBlocks = [
            TextBlock(content: .whiteboard(privateBoard.id)),
            TextBlock(content: .whiteboard(standaloneID)),
        ]
        XCTAssertTrue(DocsPrivateBoardRules.isPrivate(id: privateBoard.id, in: doc))
        XCTAssertFalse(DocsPrivateBoardRules.isPrivate(id: standaloneID, in: doc))

        let copy = DocsPrivateBoardRules.remappingCopies(in: doc)
        guard case .whiteboard(let copiedPrivID) = copy.textBlocks?[0].content,
              case .whiteboard(let copiedExternalID) = copy.textBlocks?[1].content else {
            return XCTFail("Expected both whiteboard blocks to remain intact")
        }
        XCTAssertNotEqual(copiedPrivID, privateBoard.id)
        XCTAssertEqual(copiedExternalID, standaloneID)
        XCTAssertTrue(DocsPrivateBoardRules.isPrivate(id: copiedPrivID, in: copy))
        XCTAssertFalse(DocsPrivateBoardRules.isPrivate(id: standaloneID, in: copy))
    }
}
