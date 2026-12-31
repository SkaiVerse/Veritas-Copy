import XCTest
import DocumentModel
@testable import Veritas

final class DeepSeekInlineTagCodeSpanTests: XCTestCase {
    func testMultiBacktickCodeSpanHidesTagsAndKeepsAdjacentTags() {
        let text = "`` #hidden ` literal `` #visible"
        let tokens = DocsInlineTags.scan(text, index: TextBlockIndex(text))
        XCTAssertEqual(tokens.map(\.name), ["visible"])
        let single = "`#single` #outside"
        XCTAssertEqual(DocsInlineTags.scan(single, index: TextBlockIndex(single)).map(\.name), ["outside"])
        let unclosed = "` #unclosed"
        XCTAssertTrue(DocsInlineTags.scan(unclosed, index: TextBlockIndex(unclosed)).isEmpty)
    }
}
