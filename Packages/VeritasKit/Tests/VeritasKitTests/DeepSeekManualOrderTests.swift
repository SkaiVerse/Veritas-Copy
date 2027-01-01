import XCTest
import Foundation
@testable import DocumentModel

/// Build 357 D15 (E01 E02 E04 CL-02 CL-41 CL-43 CL-67 CL-104 CL-105 CL-114 CL-117):
/// shared manual row order and collection-wide sort/filter protection.
/// These deterministic model tests use disposable stores only; SwiftUI drag/drop,
/// blue insertion guides and iPad gestures remain device/hosted checks.
final class DeepSeekManualOrderTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private final class WriteCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func increment() {
            lock.lock()
            defer { lock.unlock() }
            value += 1
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func sevenRowFixture() async throws -> (item: VeritasCollection, field: CollectionField,
                                                     ids: [UUID], gallery: CollectionSavedView,
                                                     table: CollectionSavedView) {
        let title = CollectionField(name: "Title", kind: .text)
        let records = (1...7).map { CollectionRecord(values: [title.id: .text("Row \($0)")]) }
        let gallery = CollectionSavedView(name: "Gallery", layout: .gallery)
        let table = CollectionSavedView(name: "Table")
        let item = try await store.create(VeritasCollection(name: "Seven", fields: [title],
                                                           records: records, views: [gallery, table]))
        return (item, title, records.map(\.id), gallery, table)
    }

    private func order(_ item: VeritasCollection, _ view: CollectionSavedView) throws -> [UUID] {
        try CollectionViewEvaluator.evaluate(item, view: view).groups.flatMap(\.rows).map(\.id)
    }

    private func setPositions(_ view: inout CollectionSavedView, _ proposed: [UUID],
                              in item: VeritasCollection, group: CollectionValue? = nil) throws {
        XCTAssertTrue(view.configuration.positionRows(proposed, in: item, group: group))
    }

    // Reproduces 0833/0835/0836: move #5 before #2 in Gallery, switch to Table.
    func testSharedOrderMovesSevenRowsAcrossConnectedViewsAndResetsWithoutTouchingRecords() async throws {
        let fixture = try await sevenRowFixture()
        let ids = fixture.ids
        let initialSchema = fixture.item.schemaVersion
        let expected = [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]]
        var gallery = fixture.gallery
        try setPositions(&gallery, expected, in: fixture.item)
        let moved = try await CollectionEditingSession(fixture.item).committing(.changeView(gallery), to: store)
        XCTAssertEqual(try order(moved.item, moved.item.views[0]), expected)
        XCTAssertEqual(try order(moved.item, moved.item.views[1]), expected)
        XCTAssertEqual(moved.item.schemaVersion, 7)
        // A newly added view starts from the shared order without touching other scopes.
        let added = try await CollectionEditingSession(moved.item)
            .committing(.addView(CollectionSavedView(name: "Added")), to: store)
        XCTAssertEqual(try order(added.item, added.item.views[2]), expected)
        XCTAssertEqual(try order(added.item, added.item.views[0]), expected)
        XCTAssertEqual(try order(added.item, added.item.views[1]), expected)
        // The shared order lives in the existing saved-view layout, not the record array.
        XCTAssertEqual(moved.item.records.map(\.id), ids)
        XCTAssertEqual(moved.item.records.compactMap { $0.values[fixture.field.id] },
                       (1...7).map { CollectionValue.text("Row \($0)") })

        // Reverse the move in the second view; connected views return to natural order.
        var table = added.item.views[1]
        try setPositions(&table, ids, in: added.item)
        let reversed = try await CollectionEditingSession(added.item).committing(.changeView(table), to: store)
        XCTAssertEqual(try order(reversed.item, reversed.item.views[0]), ids)
        XCTAssertEqual(try order(reversed.item, reversed.item.views[1]), ids)
        XCTAssertEqual(try order(reversed.item, reversed.item.views[2]), ids)
        XCTAssertEqual(reversed.item.schemaVersion, initialSchema)
        XCTAssertEqual(reversed.item.records.map(\.id), ids)
    }

    // 0837: a filter in a connected view suspends manual reordering everywhere,
    // preserves hidden slots and the saved order, and clears without deleting the filter.
    func testFilterInSecondViewLocksReorderAndPreservesHiddenSlotsUntilCleared() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let rank = CollectionField(name: "Rank", kind: .number)
        let records = (1...7).map { CollectionRecord(values: [title.id: .text("Row \($0)"),
                                                               rank.id: .number(Double($0))]) }
        let ids = records.map(\.id)
        let gallery = CollectionSavedView(name: "Gallery", layout: .gallery)
        let table = CollectionSavedView(name: "Table")
        let item = try await store.create(VeritasCollection(name: "Filtered", fields: [title, rank],
                                                           records: records, views: [gallery, table]))
        let expected = [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]]
        var movedGallery = item.views[0]
        try setPositions(&movedGallery, expected, in: item)
        var session = try await CollectionEditingSession(item).committing(.changeView(movedGallery), to: store)
        XCTAssertFalse(session.item.manualRowOrderLocked)

        // Add a filter in the second (Table) view; the hidden row keeps its slot.
        var filteredTable = session.item.views[1]
        filteredTable.configuration.filters = [CollectionFilter(rank.id, .differs, .number(4))]
        session = try await session.committing(.changeView(filteredTable), to: store)
        XCTAssertTrue(session.item.manualRowOrderLocked)
        let filteredOrder = try order(session.item, session.item.views[1])
        XCTAssertEqual(filteredOrder.map { ids.firstIndex(of: $0)! }, [0, 4, 1, 2, 5, 6])

        // A drop in the other view is rejected at commit; neither the filter nor
        // the saved order is deleted or reset.
        var blockedGallery = session.item.views[0]
        try setPositions(&blockedGallery, [ids[6], ids[0]], in: session.item)
        do {
            _ = try await session.committing(.changeView(blockedGallery), to: store)
            XCTFail("A filtered connected view must reject a manual order edit")
        } catch CollectionViewError.manualOrderLocked {}
        let stillLocked = try await store.load(id: item.id)
        XCTAssertEqual(stillLocked.views[1].configuration.filters,
                       [CollectionFilter(rank.id, .differs, .number(4))])
        XCTAssertEqual(try order(stillLocked, stillLocked.views[0]), expected)

        // Clearing the last restriction restores the saved order in both views.
        var clearedTable = stillLocked.views[1]
        clearedTable.configuration.filters = []
        let cleared = try await CollectionEditingSession(stillLocked).committing(.changeView(clearedTable), to: store)
        XCTAssertFalse(cleared.item.manualRowOrderLocked)
        XCTAssertEqual(try order(cleared.item, cleared.item.views[0]), expected)
        XCTAssertEqual(try order(cleared.item, cleared.item.views[1]), expected)
    }

    func testSortedOrFilteredCommitRejectsDropAndKeepsSavedOrder() async throws {
        let fixture = try await sevenRowFixture()
        let ids = fixture.ids
        let expected = [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]]
        var gallery = fixture.gallery
        try setPositions(&gallery, expected, in: fixture.item)
        let moved = try await CollectionEditingSession(fixture.item).committing(.changeView(gallery), to: store)

        // Sorting in the second view locks and hides manual order without deleting it.
        var sortedTable = moved.item.views[1]
        sortedTable.configuration.sorts = [CollectionSort(fixture.field.id, ascending: false)]
        let sorted = try await CollectionEditingSession(moved.item).committing(.changeView(sortedTable), to: store)
        XCTAssertTrue(sorted.item.manualRowOrderLocked)
        XCTAssertEqual(try order(sorted.item, sorted.item.views[1]), Array(ids.reversed()))

        var blockedGallery = sorted.item.views[0]
        try setPositions(&blockedGallery, [ids[6], ids[0]], in: sorted.item)
        do {
            _ = try await sorted.committing(.changeView(blockedGallery), to: store)
            XCTFail("A sorted connected view must reject a manual order edit")
        } catch CollectionViewError.manualOrderLocked {}
        let reloaded = try await store.load(id: fixture.item.id)
        XCTAssertEqual(try order(reloaded, reloaded.views[0]), expected)

        // A view's own filter also rejects a direct commit that changes positions.
        var filteredGallery = moved.item.views[0]
        filteredGallery.configuration.filters = [CollectionFilter(fixture.field.id, .isPresent)]
        filteredGallery.configuration.positionRows([ids[6], ids[0]], in: moved.item, group: nil)
        do {
            _ = try await CollectionEditingSession(moved.item).committing(.changeView(filteredGallery), to: store)
            XCTFail("A filtered view must reject a manual order edit")
        } catch CollectionViewError.manualOrderLocked {}

        // Removing the sort restores the saved manual order.
        var unsortedTable = sorted.item.views[1]
        unsortedTable.configuration.sorts = []
        let restored = try await CollectionEditingSession(sorted.item).committing(.changeView(unsortedTable), to: store)
        XCTAssertEqual(try order(restored.item, restored.item.views[0]), expected)
        XCTAssertEqual(try order(restored.item, restored.item.views[1]), expected)
    }

    func testStaleRevisionCancelledMoveAndSingleCheckedWrite() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let records = (1...7).map { CollectionRecord(values: [title.id: .text("Row \($0)")]) }
        let ids = records.map(\.id)
        let counter = WriteCounter()
        let counting = CollectionStore(libraryRoot: root, writeAtomically: { data, url in
            counter.increment()
            try data.write(to: url, options: .atomic)
        })
        let item = try await counting.create(VeritasCollection(name: "Writes", fields: [title], records: records,
                                                              views: [CollectionSavedView(name: "Gallery", layout: .gallery),
                                                                      CollectionSavedView(name: "Table")]))
        let expected = [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]]
        var gallery = item.views[0]
        try setPositions(&gallery, expected, in: item)
        let before = counter.count
        let moved = try await CollectionEditingSession(item).committing(.changeView(gallery), to: counting)
        XCTAssertEqual(counter.count, before + 1)
        XCTAssertNotEqual(moved.item.revision, item.revision)
        XCTAssertEqual(try order(moved.item, moved.item.views[0]), expected)
        XCTAssertEqual(try order(moved.item, moved.item.views[1]), expected)

        // A stale drop is rejected and writes nothing.
        let staleBefore = counter.count
        var staleGallery = item.views[0]
        try setPositions(&staleGallery, [ids[6], ids[0]], in: item)
        do {
            _ = try await CollectionEditingSession(item).committing(.changeView(staleGallery), to: counting)
            XCTFail("Stale layout edit must fail")
        } catch CollectionStoreError.staleRevision {}
        XCTAssertEqual(counter.count, staleBefore)

        // Cancelled/no-op lift: same target, duplicate or foreign IDs never produce an edit.
        var noOp = moved.item.views[0]
        XCTAssertFalse(noOp.configuration.positionRows(expected, in: moved.item, group: nil))
        XCTAssertFalse(noOp.configuration.positionRows([ids[0], ids[0]], in: moved.item, group: nil))
        XCTAssertFalse(noOp.configuration.positionRows([UUID(), ids[0]], in: moved.item, group: nil))
        XCTAssertEqual(counter.count, staleBefore)
    }

    func testGroupedMoveSharesOnlyThatGroupingScopeAndPreservesOtherOverrides() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let group = CollectionField(name: "Group", kind: .text)
        let records = (1...7).map { index in
            CollectionRecord(values: [title.id: .text("Row \(index)"),
                                      group.id: .text(index.isMultiple(of: 2) ? "B" : "A")])
        }
        let ids = records.map(\.id)
        var grouped = CollectionSavedView(name: "Grouped")
        grouped.configuration.grouping = CollectionSort(group.id)
        var secondGrouped = CollectionSavedView(name: "Grouped 2")
        secondGrouped.configuration.grouping = CollectionSort(group.id)
        let ungrouped = CollectionSavedView(name: "Plain")
        let item = try await store.create(VeritasCollection(name: "Groups", fields: [title, group],
                                                           records: records, views: [grouped, secondGrouped, ungrouped]))
        let initialSchema = item.schemaVersion

        // Group A: [1,3,5,7] -> move 5 before 3 => [1,5,3,7].
        var first = item.views[0]
        try setPositions(&first, [ids[0], ids[4], ids[2], ids[6]], in: item, group: .text("A"))
        var moved = try await CollectionEditingSession(item).committing(.changeView(first), to: store)
        func groups(_ item: VeritasCollection, _ view: CollectionSavedView) throws -> [String: [UUID]] {
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            return Dictionary(uniqueKeysWithValues: result.groups.compactMap { group -> (String, [UUID])? in
                guard case .text(let name) = group.id else { return nil }
                return (name, group.rows.map(\.id))
            })
        }
        for index in 0..<2 {
            let g = try groups(moved.item, moved.item.views[index])
            XCTAssertEqual(g["A"], [ids[0], ids[4], ids[2], ids[6]])
            XCTAssertEqual(g["B"], [ids[1], ids[3], ids[5]])
        }
        XCTAssertEqual(try order(moved.item, moved.item.views[2]), ids)

        // Group B: [2,4,6] -> move 6 before 2 => [6,2,4]; group A stays as ordered.
        var second = moved.item.views[1]
        try setPositions(&second, [ids[5], ids[1], ids[3]], in: moved.item, group: .text("B"))
        moved = try await CollectionEditingSession(moved.item).committing(.changeView(second), to: store)
        for index in 0..<2 {
            let g = try groups(moved.item, moved.item.views[index])
            XCTAssertEqual(g["A"], [ids[0], ids[4], ids[2], ids[6]])
            XCTAssertEqual(g["B"], [ids[5], ids[1], ids[3]])
        }
        XCTAssertEqual(try order(moved.item, moved.item.views[2]), ids)

        // Reset only group A: group B's override must survive in both grouped views.
        var resetA = moved.item.views[0]
        XCTAssertTrue(resetA.configuration.positionRows(nil, in: moved.item, group: .text("A")))
        moved = try await CollectionEditingSession(moved.item).committing(.changeView(resetA), to: store)
        for index in 0..<2 {
            let g = try groups(moved.item, moved.item.views[index])
            XCTAssertEqual(g["A"], [ids[0], ids[2], ids[4], ids[6]])
            XCTAssertEqual(g["B"], [ids[5], ids[1], ids[3]])
        }
        XCTAssertEqual(try order(moved.item, moved.item.views[2]), ids)

        // Resetting the last override returns to natural order and lower schema.
        var resetB = moved.item.views[1]
        XCTAssertTrue(resetB.configuration.positionRows(nil, in: moved.item, group: .text("B")))
        moved = try await CollectionEditingSession(moved.item).committing(.changeView(resetB), to: store)
        // Reset changes row positions, while the two views retain their grouping.
        let naturalGroups = ["A": [ids[0], ids[2], ids[4], ids[6]], "B": [ids[1], ids[3], ids[5]]]
        for index in 0..<2 {
            let view = moved.item.views[index]
            XCTAssertEqual(try groups(moved.item, view), naturalGroups)
            XCTAssertEqual(try order(moved.item, view), try order(item, item.views[index]))
        }
        XCTAssertEqual(try order(moved.item, moved.item.views[2]), ids)
        XCTAssertEqual(moved.item.records.map(\.id), ids)
        XCTAssertEqual(moved.item.schemaVersion, initialSchema)
    }

    func testBoardLaneOrderSharesWithoutChangingStatusOrFlatteningLaneOverrides() async throws {
        let status = CollectionField(name: "Status", kind: .multipleChoice,
                                     choices: [CollectionChoice(name: "A"), CollectionChoice(name: "B")])
        let a = status.choices[0].id, b = status.choices[1].id
        let records = (1...4).map { index in
            CollectionRecord(values: [status.id: index == 4 ? .multipleChoice([a])
                                                              : .multipleChoice([a, b])])
        }
        let ids = records.map(\.id)
        var board = CollectionSavedView(name: "Board", layout: .kanban)
        board.configuration.grouping = CollectionSort(status.id)
        var secondBoard = CollectionSavedView(name: "Board 2", layout: .kanban)
        secondBoard.configuration.grouping = CollectionSort(status.id)
        let table = CollectionSavedView(name: "Table")
        let item = try await store.create(VeritasCollection(name: "Lanes", fields: [status],
                                                           records: records, views: [board, secondBoard, table]))
        var first = item.views[0]
        try setPositions(&first, [ids[2], ids[0], ids[1], ids[3]], in: item, group: .singleChoice(a))
        let moved = try await CollectionEditingSession(item).committing(.changeView(first), to: store)
        func lane(_ item: VeritasCollection, _ view: CollectionSavedView, _ id: UUID) throws -> [UUID] {
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            return result.groups.first { $0.id == .singleChoice(id) }?.rows.map(\.id) ?? []
        }
        for index in 0..<2 {
            XCTAssertEqual(try lane(moved.item, moved.item.views[index], a), [ids[2], ids[0], ids[1], ids[3]])
            XCTAssertEqual(try lane(moved.item, moved.item.views[index], b), [ids[0], ids[1], ids[2]])
        }
        // Ungrouped table keeps its own scope, and status values are never edited.
        XCTAssertEqual(try order(moved.item, moved.item.views[2]), ids)
        XCTAssertEqual(moved.item.records.map { $0.values[status.id] }, records.map { $0.values[status.id] })

        // A second lane's order is independent of lane A and reset only clears its scope.
        var second = moved.item.views[1]
        try setPositions(&second, [ids[2], ids[1], ids[0]], in: moved.item, group: .singleChoice(b))
        var both = try await CollectionEditingSession(moved.item).committing(.changeView(second), to: store)
        for index in 0..<2 {
            XCTAssertEqual(try lane(both.item, both.item.views[index], a), [ids[2], ids[0], ids[1], ids[3]])
            XCTAssertEqual(try lane(both.item, both.item.views[index], b), [ids[2], ids[1], ids[0]])
        }
        var resetA = both.item.views[0]
        XCTAssertTrue(resetA.configuration.positionRows(nil, in: both.item, group: .singleChoice(a)))
        both = try await CollectionEditingSession(both.item).committing(.changeView(resetA), to: store)
        for index in 0..<2 {
            XCTAssertEqual(try lane(both.item, both.item.views[index], a), [ids[0], ids[1], ids[2], ids[3]])
            XCTAssertEqual(try lane(both.item, both.item.views[index], b), [ids[2], ids[1], ids[0]])
        }
        XCTAssertEqual(both.item.records.map { $0.values[status.id] }, records.map { $0.values[status.id] })
    }

    func testIndependentCollectionUndoRedoCopyReopenAndRestoreKeepSharedOrder() async throws {
        let fixture = try await sevenRowFixture()
        let ids = fixture.ids
        let expected = [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]]
        let otherRecords = (1...7).map { CollectionRecord(values: [fixture.field.id: .text("Other \($0)")]) }
        let other = try await store.create(VeritasCollection(name: "Other", fields: [fixture.field],
                                                            records: otherRecords,
                                                            views: [CollectionSavedView(name: "Gallery", layout: .gallery),
                                                                    CollectionSavedView(name: "Table")]))
        var gallery = fixture.gallery
        try setPositions(&gallery, expected, in: fixture.item)
        let session = try await CollectionEditingSession(fixture.item).committing(.changeView(gallery), to: store)
        let reloadedOther = try await store.load(id: other.id)
        XCTAssertEqual(try order(reloadedOther, reloadedOther.views[0]), otherRecords.map(\.id))
        XCTAssertFalse(other.manualRowOrderLocked)

        // Reopen from disk and encode/decode round-trip preserve both views' order.
        let reopened = try await store.load(id: fixture.item.id)
        XCTAssertEqual(try order(reopened, reopened.views[0]), expected)
        XCTAssertEqual(try order(reopened, reopened.views[1]), expected)
        let decoded = try JSONDecoder().decode(VeritasCollection.self, from: JSONEncoder().encode(reopened))
        XCTAssertEqual(try order(decoded, decoded.views[0]), expected)
        XCTAssertEqual(try order(decoded, decoded.views[1]), expected)

        // Undo restores natural order in both views; redo restores the shared move.
        let undone = try await session.committing(.undo, to: store)
        XCTAssertEqual(try order(undone.item, undone.item.views[0]), ids)
        XCTAssertEqual(try order(undone.item, undone.item.views[1]), ids)
        let redone = try await undone.committing(.redo, to: store)
        XCTAssertEqual(try order(redone.item, redone.item.views[0]), expected)
        XCTAssertEqual(try order(redone.item, redone.item.views[1]), expected)

        // Copy remaps every record ID while keeping the shared order independent.
        let copy = try redone.item.duplicate(named: "Copy")
        let copyOrder = expected.map { original in
            let index = ids.firstIndex(of: original)!
            return copy.records[index].id
        }
        XCTAssertEqual(try order(copy, copy.views[0]), copyOrder)
        XCTAssertEqual(try order(copy, copy.views[1]), copyOrder)
        XCTAssertTrue(Set(copy.records.map(\.id)).isDisjoint(with: Set(ids)))
        XCTAssertEqual(try order(redone.item, redone.item.views[0]), expected)

        // Files backup restore keeps the shared order in both views.
        let destination = CollectionStore(libraryRoot: root.appendingPathComponent("Restored"))
        let files = try store.legacyBackupFiles()
        // Both the edited collection and the independent control were persisted.
        XCTAssertEqual(files.count, 2)
        let report = destination.restoreLegacyBackupFiles(files, policy: .keepLocal)
        XCTAssertEqual(report.restored, 2)
        XCTAssertEqual(report.failed, 0)
        XCTAssertEqual(report.kept, 0)
        let restoredOther = try await destination.load(id: other.id)
        XCTAssertEqual(restoredOther.records.map(\.id), otherRecords.map(\.id))
        for view in restoredOther.views {
            XCTAssertEqual(try order(restoredOther, view), otherRecords.map(\.id))
        }
        let restored = try await destination.load(id: fixture.item.id)
        XCTAssertEqual(try order(restored, restored.views[0]), expected)
        XCTAssertEqual(try order(restored, restored.views[1]), expected)
    }
}
