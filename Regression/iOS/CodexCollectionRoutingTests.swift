import XCTest
import DocumentModel
@testable import Veritas

final class CodexCollectionRoutingTests: XCTestCase {
    func testStoredTitleRemainsTheOnlyOpenerWhenColumnsMoveOrHide() {
        let a = CollectionField(id: UUID(), name: "Name", kind: .text)
        let b = CollectionField(id: UUID(), name: "Number", kind: .number)
        let c = CollectionField(id: UUID(), name: "Other", kind: .text)
        let title = DocsRecordDraft.titleField(in: [a, b, c])
        XCTAssertEqual(title?.id, a.id)
        let visibleOrders: [[CollectionField]] = [[a, b, c], [c, a], [b, c, a], [c], [b, c], []]
        for fields in visibleOrders {
            let openers = fields.filter { $0.id == title?.id }.map { $0.id }
            XCTAssertEqual(openers, fields.contains(where: { $0.id == a.id }) ? [a.id] : [])
        }
        XCTAssertNil(DocsRecordDraft.titleField(in: [b, c]))
        XCTAssertNil(DocsRecordDraft.titleField(in: []))
    }
}
