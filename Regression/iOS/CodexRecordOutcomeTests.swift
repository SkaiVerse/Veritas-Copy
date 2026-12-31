import XCTest
import DocumentModel
@testable import Veritas

final class CodexRecordOutcomeTests: XCTestCase {
    @MainActor
    func testDeletedOrFilteredNoticeOnlyClearsItsOwningPaneOnce() {
        let item = UUID(), link = UUID(), view = UUID()
        let origin = DocsRecordOrigin(placementID: link, viewID: view, recordID: item,
                                      groupOccurrence: "group", rowIndex: 3, horizontalOffset: 12,
                                      searchQuery: "old", isSearching: true, collapsedGroups: [],
                                      isSecondaryPane: true)
        for text in ["Record deleted.", "Saved. This view’s filters hide the record."] {
            var state = DocsCollectionUIState()
            state.activeRecordID = item
            state.searchQuery = "mine"
            state.horizontalOffset = 25
            state.lastRecordOrigin = origin
            let request = DocsRecordReturn(origin: origin, selectionOnly: true, message: text)
            state.restore(request, placement: UUID(), view: view, secondary: true)
            state.restore(request, placement: link, view: UUID(), secondary: true)
            state.restore(request, placement: link, view: view, secondary: false)
            XCTAssertEqual(state.activeRecordID, item)
            XCTAssertNil(state.returnBanner)
            state.restore(request, placement: link, view: view, secondary: true)
            XCTAssertNil(state.activeRecordID)
            XCTAssertNil(state.lastRecordOrigin)
            XCTAssertNil(state.restored)
            XCTAssertEqual(state.returnBanner, text)
            XCTAssertEqual(state.horizontalOffset, 25)
            XCTAssertEqual(state.searchQuery, "mine")
            XCTAssertFalse(request.ownsRowScroll(for: item))
            state.applySavedOutcome(item, message: nil, destination: origin)
            state.restore(request, placement: link, view: view, secondary: true)
            XCTAssertEqual(state.lastRecordOrigin?.recordID, item)
            XCTAssertEqual(state.activeRecordID, item)
            XCTAssertNil(state.returnBanner)
        }
    }
}
