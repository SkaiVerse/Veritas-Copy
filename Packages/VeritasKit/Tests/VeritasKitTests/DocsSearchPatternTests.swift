import XCTest
import DocumentModel

final class DocsSearchPatternTests: XCTestCase {
    func testAlternationYearTaskIDsAndExactUTF16Positions() throws {
        let source = "😀 task-42 TASK-103 task-a"
        let ids = try DocsSearchPattern("task-[0-9]+")
        XCTAssertEqual(try ids.ranges(in: source), [NSRange(location: 3, length: 7), NSRange(location: 11, length: 8)])
        XCTAssertEqual(try DocsSearchPattern("task-\\d+", matchCase: true).ranges(in: source).count, 1)
        XCTAssertEqual(try DocsSearchPattern("202[0-9]").ranges(in: "2019 2020 2021", limit: 1),
                       [NSRange(location: 5, length: 4)])
        XCTAssertEqual(try DocsSearchPattern("#(todo|done)").ranges(in: "#todo #other #done").count, 2)
        XCTAssertTrue(try DocsSearchPattern("👩").ranges(in: "👩‍👧").isEmpty)
        XCTAssertEqual(try DocsSearchPattern("\\+").ranges(in: "a+b").first?.location, 1)
    }

    func testInvalidExpensiveAndPartialResultsAreRejected() throws {
        for pattern in ["", "[", "(", "x*", "a|", "(a+)+", "(a|aa)*", "(?i)hello", "(a)\\1",
                        "a{99999}", ".*a.*b", "x+\u{301}y+", String(repeating: "a", count: 129)] {
            XCTAssertThrowsError(try DocsSearchPattern(pattern), pattern)
        }
        let pattern = try DocsSearchPattern("a")
        XCTAssertThrowsError(try pattern.ranges(in: String(repeating: "a", count: 10_001)))
        XCTAssertThrowsError(try pattern.ranges(in: String(repeating: "z", count: DocsSearchPattern.maxInput + 1)))
    }

    func testCancelledScanDoesNotPublishAnyMatches() async {
        let scan = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DocsSearchPattern("a").ranges(in: "a")
        }
        do {
            _ = try await scan.value
            XCTFail("Cancelled scan returned a partial result")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }
}
