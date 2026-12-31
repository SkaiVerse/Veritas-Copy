import XCTest
@testable import Veritas

final class CodexSwipeContinuityTests: XCTestCase {
    func testReflowCoalescesUntilBothOwnersFinish() {
        var gate = DocsDirectReflowGate()
        let token = UUID()
        XCTAssertFalse(gate.deferIfBusy(token))
        gate.begin(token, .entry)
        XCTAssertTrue(gate.deferIfBusy(token))
        gate.begin(token, .surface)
        XCTAssertTrue(gate.deferIfBusy(token))
        XCTAssertFalse(gate.end(token, .entry))
        XCTAssertTrue(gate.end(token, .surface))
        XCTAssertFalse(gate.end(token, .surface))
        XCTAssertFalse(gate.deferIfBusy(token))
    }

    func testReplacedLayoutCannotRefreshNewSelectionOrOtherPane() {
        var left = DocsDirectReflowGate()
        var right = DocsDirectReflowGate()
        let old = UUID(), new = UUID()
        left.begin(old, .surface)
        XCTAssertTrue(left.deferIfBusy(old))
        XCTAssertFalse(right.deferIfBusy(old))
        left.begin(new, .entry)
        XCTAssertFalse(left.end(old, .surface))
        XCTAssertFalse(left.deferIfBusy(old))
        XCTAssertTrue(left.deferIfBusy(new))
        XCTAssertFalse(left.end(new, .surface))
        XCTAssertTrue(left.end(new, .entry))
    }
}
