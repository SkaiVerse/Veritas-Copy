import XCTest
import SwiftUI
@testable import Veritas

final class DocsParityTests: XCTestCase {
    func testDynamicTitleScalingMatchesCraftCharacterTiers() {
        let shortTitle = "Quarterly Plan"
        let mediumTitle = String(repeating: "a", count: 65)
        let longTitle = String(repeating: "b", count: 120)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: false), 40)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: false), 30)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: false), 24)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: true), 32)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: true), 26)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: true), 21)
    }

    func testDynamicTitleWeightStepsDownForLongTitles() {
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: "Short"), .bold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "x", count: 60)), .semibold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "y", count: 110)), .medium)
    }

    func testDynamicTitleBoundaryValuesStayMonotonic() {
        let at50 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 50), compact: false)
        let at51 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 51), compact: false)
        let at100 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 100), compact: false)
        let at101 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 101), compact: false)
        XCTAssertGreaterThan(at50, at51)
        XCTAssertEqual(at51, at100)
        XCTAssertGreaterThan(at100, at101)
    }
}
