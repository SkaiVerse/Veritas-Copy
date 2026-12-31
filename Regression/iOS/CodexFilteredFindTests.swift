import XCTest
import DocumentModel
@testable import Veritas

final class CodexFilteredFindTests: XCTestCase {
    @MainActor
    func testHiddenMatchUsesOnlyItsExactRecordWithoutRelaxingVisibleOrStaleRoutes() async throws {
        let field = CollectionField(name: "Score", kind: .number)
        let visible = CollectionRecord(values: [field.id: .number(2)])
        let hidden = CollectionRecord(values: [field.id: .number(1)], pageText: "Gamma")
        var config = CollectionViewConfiguration()
        config.filters = [CollectionFilter(field.id, .greaterOrEqual, .number(2))]
        let view = CollectionSavedView(name: "Passing", configuration: config)
        let item = VeritasCollection(name: "Items", fields: [field], records: [visible, hidden], views: [view])
        let result = try await CollectionTablePresentation.make(item, view: view, savedRecord: nil)
        XCTAssertEqual(result.pageOrder.map(\.id), [visible.id])
        XCTAssertNotNil(DocsFindRecords.snippet(hidden, fields: item.fields, query: "Gamma",
                                                options: DocsFindOptions(regularExpression: false)))
        func open(_ id: UUID, allow: Bool, revision: UUID? = nil, viewID: UUID? = nil) throws -> DocsRecordOpening {
            try DocsRecordOpening(id, item: item, viewID: viewID ?? view.id, revision: revision ?? item.revision,
                                  snapshot: result, allowHiddenHit: allow)
        }
        let found = try open(hidden.id, allow: true)
        XCTAssertTrue(found.outsideView)
        XCTAssertEqual(found.page.initial.id, hidden.id)
        XCTAssertEqual(found.page.order.map(\.id), [hidden.id])
        XCTAssertFalse(found.page.isNew)
        XCTAssertFalse(try open(visible.id, allow: false).outsideView)
        XCTAssertThrowsError(try open(hidden.id, allow: false))
        XCTAssertThrowsError(try open(hidden.id, allow: true, revision: UUID()))
        XCTAssertThrowsError(try open(hidden.id, allow: true, viewID: UUID()))
        XCTAssertThrowsError(try open(UUID(), allow: true))
    }
}
