import XCTest
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekFindLimitTests: XCTestCase {
    func testPatternLimitStopsRepeatedInputAtCallerBound() throws {
        let text = String(repeating: "a", count: 10_001)
        var options = DocsFindOptions()
        options.regularExpression = true
        XCTAssertEqual(try options.checkedRanges(in: text, query: "a", limit: 0), [])
        XCTAssertEqual(try options.checkedRanges(in: text, query: "a", limit: 1),
                       [NSRange(location: 0, length: 1)])
        XCTAssertEqual(try options.checkedRanges(in: text, query: "a", limit: 3),
                       [NSRange(location: 0, length: 1),
                        NSRange(location: 1, length: 1),
                        NSRange(location: 2, length: 1)])
        XCTAssertThrowsError(try options.checkedRanges(in: text, query: "a"))
        XCTAssertThrowsError(try options.checkedRanges(in: "a", query: "(", limit: 1))
        XCTAssertThrowsError(try options.checkedRanges(in: "a", query: String(repeating: "a", count: 129), limit: 1))
        let oversized = String(repeating: "a", count: DocsSearchPattern.maxInput + 1)
        XCTAssertThrowsError(try options.checkedRanges(in: oversized, query: "a", limit: 1))
    }

    func testPatternPostFiltersStillFindLaterEligibleMatches() throws {
        var options = DocsFindOptions()
        options.regularExpression = true
        options.wholeWords = true
        let words = "scatter cat_ cat cat"
        let ranges = try options.checkedRanges(in: words, query: "cat", limit: 1)
        XCTAssertEqual(ranges, [NSRange(location: 13, length: 3)])
        XCTAssertEqual(options.ranges(in: words, query: "cat", limit: 3).count, 2)

        let hidden = TextBlock()
        let target = TextBlock(kind: .page)
        let text = "task hidden\ntask target"
        let index = TextBlockIndex(text, saved: [hidden, target])
        var scoped = DocsFindOptions()
        scoped.regularExpression = true
        scoped.pageOnly = true
        let found = try scoped.checkedRanges(in: text, query: "task", limit: 1, index: index, page: target.id)
        XCTAssertEqual(found.map { (text as NSString).substring(with: $0) }, ["task"])
        XCTAssertEqual(found.first?.location, 12)
        XCTAssertTrue(try scoped.checkedRanges(in: text, query: "task", limit: 1,
                                              index: index, page: UUID()).isEmpty)

        var accents = DocsFindOptions()
        accents.regularExpression = true
        accents.wholeWords = true
        XCTAssertEqual(try accents.checkedRanges(in: "Cafe\u{301} Cafeteria", query: "cafe", limit: 1), [])
        XCTAssertEqual(try accents.checkedRanges(in: "Cafe\u{301} Cafeteria", query: "Cafe\u{301}", limit: 1),
                       [NSRange(location: 0, length: 5)])
        let emoji = "👩‍🚀 😀"
        XCTAssertEqual(try accents.checkedRanges(in: emoji, query: "😀", limit: 1),
                       [(emoji as NSString).range(of: "😀")])
        XCTAssertTrue(try accents.checkedRanges(in: emoji, query: "👩", limit: 1).isEmpty)
    }
}
