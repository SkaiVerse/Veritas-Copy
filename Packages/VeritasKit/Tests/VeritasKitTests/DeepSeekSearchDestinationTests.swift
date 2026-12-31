import XCTest
@testable import DocumentModel

final class DeepSeekSearchDestinationTests: XCTestCase {
    func testBoardFallbackPrefersExactMatchedTextOverEarlierFuzzyCandidate() {
        let boardA = DocsPrivateBoard(title: "A", payloadFilename: "a.json", searchableText: "alpha two")
        let boardB = DocsPrivateBoard(title: "B", payloadFilename: "b.json", searchableText: "alpha one")
        let boardC = DocsPrivateBoard(title: "ExactTitle", payloadFilename: "c.json", searchableText: "alpha body")
        let blockA = TextBlock(content: .whiteboard(boardA.id))
        let blockB = TextBlock(content: .whiteboard(boardB.id))
        let blockC = TextBlock(content: .whiteboard(boardC.id))
        var parent = VeritasDocument(title: "Project", layoutMode: .textDocument, richBodyPlainText: "A\nB\nC")
        parent.docsPrivateBoards = [boardA, boardB, boardC]
        parent.textBlocks = [blockA, blockB, blockC]
        XCTAssertEqual(TextBlockSearch.destination(in: parent, matched: "alpha one", query: "alpha")?.blockID,
                       blockB.id)
        XCTAssertEqual(TextBlockSearch.destination(in: parent, matched: "ExactTitle", query: "alpha")?.blockID,
                       blockC.id)
        XCTAssertEqual(TextBlockSearch.destination(in: parent, matched: "alpha", query: "alpha")?.blockID,
                       blockA.id)
        XCTAssertNil(TextBlockSearch.destination(in: parent, matched: "missing", query: "missing"))
        XCTAssertNil(TextBlockSearch.destination(in: parent, matched: "alpha one", query: "alpha",
                                                  allowLegacyBoardFallback: false))
        parent.docsPrivateBoards?[2].title = "alpha title"
        XCTAssertEqual(TextBlockSearch.destination(in: parent, matched: "alpha title", query: "alpha")?.blockID,
                       blockC.id)
    }
}
