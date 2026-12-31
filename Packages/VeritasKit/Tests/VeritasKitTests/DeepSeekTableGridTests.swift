import XCTest
@testable import DocumentModel

final class DeepSeekTableGridTests: XCTestCase {
    func testHasSameGridDetectsColumnMetadataOverwrittenByApplyGrid() {
        let first = UUID(), second = UUID()
        var original = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 120, height: 40),
                                          rows: 1, columns: 2)
        original.docsColumnIDs = [first, second]
        original.docsColumnSummaries = [first: "Sum"]
        XCTAssertTrue(original.hasSameGrid(as: original))
        var changedSummary = original
        changedSummary.docsColumnSummaries = [first: "Average"]
        XCTAssertFalse(original.hasSameGrid(as: changedSummary))
        var changedIDs = original
        changedIDs.docsColumnIDs = [second, first]
        XCTAssertFalse(original.hasSameGrid(as: changedIDs))
        var cleared = original
        cleared.docsColumnIDs = nil
        cleared.docsColumnSummaries = nil
        XCTAssertFalse(original.hasSameGrid(as: cleared))
    }
}
