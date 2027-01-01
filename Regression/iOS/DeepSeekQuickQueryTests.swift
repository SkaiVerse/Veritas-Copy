import Foundation
import XCTest
import DocumentModel
@testable import Veritas

final class DeepSeekQuickQueryTests: XCTestCase {
    private func row(title: String = "Project Plan", path: String = "Work",
                     aliases: String = "", kind: String = "Doc") -> DocsQuickRow {
        DocsQuickRow(target: .root(UUID()), title: title, path: path, kind: kind, aliases: aliases)
    }

    func testPatternDestinationChecksEveryFieldInEitherOrder() {
        let oversized = String(repeating: "a", count: DocsSearchPattern.maxInput + 1)
        let shortPositive = row(title: "Project Plan", path: "Work", aliases: oversized)
        XCTAssertThrowsError(try DocsSearchQuery("regex:Project").matchingDestinations([shortPositive])) { error in
            XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
        }
        let oversizedFirst = row(title: oversized, path: "Work", aliases: "Project Plan")
        XCTAssertThrowsError(try DocsSearchQuery("regex:Project").matchingDestinations([oversizedFirst])) { error in
            XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
        }
        XCTAssertFalse(shortPositive.matches("regex:Project"))
        let valid = row(title: "Project Plan", path: "Work", aliases: "Release")
        XCTAssertEqual(try DocsSearchQuery("regex:Project").matchingDestinations([valid]).map(\.target),
                       [valid.target])
    }

    func testNegativePatternCannotHideOversizedLaterField() throws {
        let oversized = String(repeating: "a", count: DocsSearchPattern.maxInput + 1)
        let matchedTitle = row(title: "Project Plan", path: "Work", aliases: oversized)
        for input in ["-regex:Project", "-regex:Work", "-regex:missing"] {
            XCTAssertThrowsError(try DocsSearchQuery(input).matchingDestinations([matchedTitle])) { error in
                XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
            }
        }
        let clean = row(title: "Project Plan", path: "Work", aliases: "Archive")
        XCTAssertTrue(try DocsSearchQuery("Project -Archive").matchingDestinations([clean]).isEmpty)
        XCTAssertTrue(try DocsSearchQuery("regex:Proj -regex:Archive").matchingDestinations([clean]).isEmpty)
        XCTAssertTrue(try DocsSearchQuery("regex:Proj -regex:Work").matchingDestinations([clean]).isEmpty)
        XCTAssertEqual(try DocsSearchQuery("regex:Arch").matchingDestinations([clean]).map(\.target), [clean.target])
    }

    func testPatternLimitSurfacesAfterEarlierTermMiss() {
        let oversized = String(repeating: "a", count: DocsSearchPattern.maxInput + 1)
        let validAlias = row(title: "Project Plan", path: "Work", aliases: oversized)
        for input in ["missing regex:Plan", "missing -regex:Work"] {
            XCTAssertThrowsError(try DocsSearchQuery(input).matchingDestinations([validAlias])) { error in
                XCTAssertEqual(error as? DocsSearchPattern.Failure, .tooMuchWork)
            }
        }
    }

    func testQuotedSmartEmojiAndExcludedFieldSemanticsRemain() throws {
        let excluded = row(title: "Campaign 😀", path: "Work 2024", aliases: "Draft plan")
        let visible = row(title: "Campaign 😀", path: "Work 2024", aliases: "Final plan")
        let input = "“campaign 😀” -draft regex:20[0-9]+"
        XCTAssertTrue(try DocsSearchQuery(input).matchingDestinations([excluded]).isEmpty)
        let rows = try DocsSearchQuery(input).matchingDestinations([excluded, visible])
        XCTAssertEqual(rows.map(\.target), [visible.target])
        XCTAssertEqual(rows.map(\.title), ["Campaign 😀"])
        XCTAssertEqual(rows.map(\.path), ["Work 2024"])
        XCTAssertEqual(rows.map(\.kind), ["Doc"])
        let north = row(title: "Same", path: "North / A")
        let south = row(title: "Same", path: "South / B")
        XCTAssertNotEqual(north.target, south.target)
        XCTAssertEqual(try DocsSearchQuery("same").matchingDestinations([north, south]).map(\.target),
                       [north.target, south.target])
    }

    func testInvalidQueryProblemsFailClosedWithoutReturningRows() {
        let valid = row()
        for input in ["regex:(", "regex:(a+)+", String(repeating: "x", count: 513),
                      String(repeating: "a ", count: 33)] {
            let query = DocsSearchQuery(input)
            XCTAssertNotNil(query.problem)
            XCTAssertThrowsError(try query.matchingDestinations([valid]))
            XCTAssertFalse(valid.matches(input))
        }
    }

    @MainActor
    func testMatchingDestinationsPropagatesCancellation() async {
        let valid = row()
        let task: Task<Bool, Never> = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try DocsSearchQuery("regex:Proj").matchingDestinations([valid])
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
