import XCTest
import DocumentModel
@testable import Veritas

/// Build 357 D15 (E01 E02 E04 CL-02 CL-41 CL-43 CL-67 CL-104 CL-105 CL-114 CL-117):
/// shared manual row order and sort/filter lock at the DocsRowOrder boundary.
/// These hosted tests exercise the real projection and synchronous save closure;
/// SwiftUI drag guides, touches, VoiceOver and iPad popovers remain device checks.
final class DeepSeekManualOrderTests: XCTestCase {
    private func sevenRows() -> (item: VeritasCollection, ids: [UUID], gallery: CollectionSavedView,
                                  table: CollectionSavedView) {
        let title = CollectionField(name: "Title", kind: .text)
        let records = (1...7).map { CollectionRecord(values: [title.id: .text("Row \($0)")]) }
        let gallery = CollectionSavedView(name: "Gallery", layout: .gallery)
        let table = CollectionSavedView(name: "Table")
        let item = VeritasCollection(name: "Seven", fields: [title], records: records, views: [gallery, table])
        return (item, records.map(\.id), gallery, table)
    }

    func testSevenRowMoveSavesOneSharedLayoutEditWithoutChangingLocalState() async throws {
        let fixture = sevenRows()
        let projection = try await DocsCollectionInlineProjection.make(fixture.item, viewID: fixture.gallery.id)
        let group = try XCTUnwrap(projection.result.groups.first)
        var order = DocsRowOrder()
        var saved = [CollectionSavedView]()
        XCTAssertTrue(order.move(fixture.ids[4], onto: fixture.ids[1], in: group,
                                 projection: projection, query: "", save: { saved.append($0) }))
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(order, DocsRowOrder())
        let next = try XCTUnwrap(saved.first)
        XCTAssertEqual(next.id, fixture.gallery.id)
        let expected = [fixture.ids[0], fixture.ids[4], fixture.ids[1], fixture.ids[2],
                        fixture.ids[3], fixture.ids[5], fixture.ids[6]]
        let evaluated = try CollectionViewEvaluator.evaluate(fixture.item, view: next)
        XCTAssertEqual(evaluated.groups.flatMap(\.rows).map(\.id), expected)
        XCTAssertEqual(fixture.item.records.map(\.id), fixture.ids)
        XCTAssertNotEqual(fixture.table.id, fixture.gallery.id)
    }

    func testConnectedSortOrFilterRejectsMoveAndResetWithoutSaving() async throws {
        let fixture = sevenRows()
        var filteredItem = fixture.item
        filteredItem.views[1].configuration.filters = [CollectionFilter(filteredItem.fields[0].id, .isPresent)]
        let filteredProjection = try await DocsCollectionInlineProjection.make(filteredItem, viewID: fixture.gallery.id)
        let filteredGroup = try XCTUnwrap(filteredProjection.result.groups.first)
        XCTAssertTrue(filteredProjection.item.manualRowOrderLocked)
        var order = DocsRowOrder()
        var saved = [CollectionSavedView]()
        XCTAssertFalse(order.move(fixture.ids[4], onto: fixture.ids[1], in: filteredGroup,
                                  projection: filteredProjection, query: "", save: { saved.append($0) }))
        order.reset(filteredProjection, group: filteredGroup.id, save: { saved.append($0) })
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(order, DocsRowOrder())
        XCTAssertFalse(order.move(fixture.ids[4], onto: fixture.ids[1], in: filteredGroup,
                                  projection: filteredProjection, query: ""))

        var sortedItem = fixture.item
        sortedItem.views[0].configuration.sorts = [CollectionSort(sortedItem.fields[0].id)]
        let sortedProjection = try await DocsCollectionInlineProjection.make(sortedItem, viewID: fixture.gallery.id)
        let sortedGroup = try XCTUnwrap(sortedProjection.result.groups.first)
        XCTAssertTrue(sortedProjection.item.manualRowOrderLocked)
        XCTAssertFalse(order.move(fixture.ids[4], onto: fixture.ids[1], in: sortedGroup,
                                  projection: sortedProjection, query: "", save: { saved.append($0) }))
        XCTAssertTrue(saved.isEmpty)
        XCTAssertTrue(CollectionViewError.manualOrderLocked.localizedDescription.contains("shared"))
        XCTAssertTrue(CollectionViewError.manualOrderLocked.localizedDescription.contains("every view"))

        // Independent Collection remains unlocked and can save its own shared move.
        let independent = sevenRows()
        let independentProjection = try await DocsCollectionInlineProjection.make(independent.item,
                                                                                  viewID: independent.gallery.id)
        let independentGroup = try XCTUnwrap(independentProjection.result.groups.first)
        XCTAssertFalse(independentProjection.item.manualRowOrderLocked)
        XCTAssertTrue(order.move(independent.ids[4], onto: independent.ids[1], in: independentGroup,
                                 projection: independentProjection, query: "", save: { saved.append($0) }))
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.id, independent.gallery.id)
    }

    func testCancelledHiddenOrSameTargetLiftNeverSaves() async throws {
        let fixture = sevenRows()
        let projection = try await DocsCollectionInlineProjection.make(fixture.item, viewID: fixture.gallery.id)
        let group = try XCTUnwrap(projection.result.groups.first)
        var order = DocsRowOrder()
        var saved = [CollectionSavedView]()
        XCTAssertFalse(order.move(fixture.ids[0], onto: fixture.ids[0], in: group,
                                  projection: projection, query: "", save: { saved.append($0) }))
        // Search hides the target row, so a lift/drop cannot resolve it.
        XCTAssertFalse(order.move(fixture.ids[0], onto: fixture.ids[4], in: group,
                                  projection: projection, query: "Row 1", save: { saved.append($0) }))
        XCTAssertTrue(saved.isEmpty)

        // Detached/local order can be cancelled by reset without touching a saved view.
        XCTAssertTrue(order.move(fixture.ids[4], onto: fixture.ids[1], in: group,
                                 projection: projection, query: ""))
        let local = order.rows(in: group, projection: projection, query: "")
        XCTAssertEqual(local.map(\.id), [fixture.ids[0], fixture.ids[4], fixture.ids[1], fixture.ids[2],
                                         fixture.ids[3], fixture.ids[5], fixture.ids[6]])
        order.reset(projection, group: group.id)
        XCTAssertEqual(order, DocsRowOrder())
        XCTAssertTrue(saved.isEmpty)
    }
}
