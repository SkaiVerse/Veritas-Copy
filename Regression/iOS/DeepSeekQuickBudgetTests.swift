import Foundation
import XCTest
import DocumentModel
@testable import Veritas

final class DeepSeekQuickBudgetTests: XCTestCase {
    private final class TestClock: @unchecked Sendable {
        private let times: [TimeInterval]
        private(set) var reads = 0
        private let onRead: ((Int) -> Void)?

        init(_ times: [TimeInterval], onRead: ((Int) -> Void)? = nil) {
            self.times = times
            self.onRead = onRead
        }

        func read() -> TimeInterval {
            let value = reads < times.count ? times[reads] : (times.last ?? 0)
            reads += 1
            onRead?(reads)
            return value
        }
    }

    private func row(title: String = "Project Plan", path: String = "Work",
                     aliases: String = "") -> DocsQuickRow {
        DocsQuickRow(target: .root(UUID()), title: title, path: path, kind: "Doc", aliases: aliases)
    }

    func testSingleFinalPatternRowOverrunIsNotPublished() {
        let single = row()
        let clock = TestClock([0, 0, 0.11])
        XCTAssertThrowsError(try DocsSearchQuery("regex:Project").matchingDestinations([single], now: clock.read)) { error in
            XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
        }
        XCTAssertEqual(clock.reads, 3)
    }

    func testLastRowOverrunWithEarlierMatchesIsNotPublished() {
        let rows = [row(title: "Project Plan"), row(title: "Project Notes", path: "Archive")]
        let clock = TestClock([0, 0, 0, 0.11])
        XCTAssertThrowsError(try DocsSearchQuery("regex:Project").matchingDestinations(rows, now: clock.read)) { error in
            XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
        }
        XCTAssertEqual(clock.reads, 4)
    }

    func testBudgetThresholdBoundaryIsUnchanged() throws {
        let rows = [row(title: "Project Plan"), row(title: "Project Notes")]
        let allowed = TestClock([0, 0, 0, 0.1])
        XCTAssertEqual(try DocsSearchQuery("Project").matchingDestinations(rows, now: allowed.read).map(\.target),
                       rows.map(\.target))
        let rejected = TestClock([0, 0, 0, 0.1001])
        XCTAssertThrowsError(try DocsSearchQuery("Project").matchingDestinations(rows, now: rejected.read)) { error in
            XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
        }
    }

    func testLiteralNegativeAndEarlyMissRowsEnforceFinalBudget() {
        let target = row(title: "Project Plan", path: "Work", aliases: "Archive")
        for input in ["Project", "Project -Archive", "missing regex:Project", "-regex:Work", "-Project"] {
            let clock = TestClock([0, 0, 0.11])
            XCTAssertThrowsError(try DocsSearchQuery(input).matchingDestinations([target], now: clock.read), input) { error in
                XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork, input)
            }
            XCTAssertEqual(clock.reads, 3, input)
        }
    }

    func testLiteralNegativeAndMissSemanticsWithoutOverrun() throws {
        let target = row(title: "Project Plan", path: "Work", aliases: "Archive Draft")
        XCTAssertEqual(try DocsSearchQuery("project")
            .matchingDestinations([target], now: TestClock([0, 0, 0]).read).map(\.target), [target.target])
        XCTAssertTrue(try DocsSearchQuery("project -archive")
            .matchingDestinations([target], now: TestClock([0, 0, 0]).read).isEmpty)
        XCTAssertTrue(try DocsSearchQuery("-project")
            .matchingDestinations([target], now: TestClock([0, 0, 0]).read).isEmpty)
        XCTAssertTrue(try DocsSearchQuery("missing")
            .matchingDestinations([target], now: TestClock([0, 0, 0]).read).isEmpty)
    }

    func testOversizedLaterFieldStillFailsForPositiveAndNegativePatterns() {
        let oversized = String(repeating: "a", count: DocsSearchPattern.maxInput + 1)
        let target = row(title: "Project Plan", path: "Work", aliases: oversized)
        for input in ["regex:Project", "-regex:Project"] {
            let clock = TestClock([0, 0, 0.11])
            XCTAssertThrowsError(try DocsSearchQuery(input).matchingDestinations([target], now: clock.read), input) { error in
                XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork, input)
            }
        }
    }

    @MainActor
    func testCancellationDuringFinalLiteralRowIsNotDelivered() async {
        let single = row()
        let clock = TestClock([0, 0, 0]) { reads in
            if reads == 2 { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let task: Task<Bool, Never> = Task { @MainActor in
            do {
                _ = try DocsSearchQuery("Project").matchingDestinations([single], now: clock.read)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        let cancelled = await task.value
        XCTAssertTrue(cancelled)
    }

    @MainActor
    func testCancellationAtFinalPatternDeliveryIsObserved() async {
        let single = row()
        let clock = TestClock([0, 0, 0, 0]) { reads in
            if reads == 3 { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let task: Task<Bool, Never> = Task { @MainActor in
            do {
                _ = try DocsSearchQuery("regex:Project").matchingDestinations([single], now: clock.read)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        let cancelled = await task.value
        XCTAssertTrue(cancelled)
    }
}
