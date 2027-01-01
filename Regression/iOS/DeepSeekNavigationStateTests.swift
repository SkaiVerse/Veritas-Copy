import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DeepSeekNavigationStateTests: XCTestCase {
    private func makeIndex(_ blocks: [TextBlock], lines: [String]? = nil,
                           file: StaticString = #filePath, line: UInt = #line) -> TextBlockIndex {
        let content = lines ?? blocks.indices.map { "Line \($0)" }
        XCTAssertEqual(content.count, blocks.count, file: file, line: line)
        let index = TextBlockIndex(content.joined(separator: "\n"), saved: blocks)
        XCTAssertEqual(index.blocks.map(\.id), blocks.map(\.id),
                       "Fixture blocks must form a valid saved hierarchy", file: file, line: line)
        return index
    }

    @MainActor
    private func entry(destination: [UUID], route: [UUID], note: UUID, block: UUID,
                       index: TextBlockIndex, find: DocsFindState = DocsFindState()) -> DocsInspectorReturn {
        let body = UITextView()
        body.text = "Entry"
        let position = DocsPagePosition(note: note, block: block, body: body, index: index)
        var previous = DocsPageRoute()
        previous.path = route
        return DocsInspectorReturn(destination: destination, route: previous, position: position, find: find)
    }

    @MainActor
    func testHistoryDestinationReconcilesWithReparentedPage() {
        let a = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        let b = TextBlock(kind: .page)
        let note = UUID()
        let initial = makeIndex([a, child, b])
        var find = DocsFindState(query: "keep me", replacement: "next", match: 2)
        find.options.matchCase = true
        var state = DocsNavigationState()
        state.route.path = [a.id, child.id]
        state.find = find
        state.history = [entry(destination: [a.id, child.id], route: [a.id], note: note,
                               block: child.id, index: initial, find: find)]
        XCTAssertFalse(state.reconcile(with: initial))
        XCTAssertEqual(state.history.map(\.destination), [[a.id, child.id]])
        XCTAssertEqual(state.history.first?.find, find)

        let moved = makeIndex([a, b, child])
        XCTAssertFalse(state.reconcile(with: moved))
        XCTAssertEqual(state.route.path, [b.id, child.id])
        XCTAssertEqual(state.history.map(\.destination), [[b.id, child.id]])
        XCTAssertEqual(state.history.first?.find, find)
        XCTAssertEqual(state.history.first?.position.note, note)
        XCTAssertEqual(state.find, find)
    }

    @MainActor
    func testValidSiblingReorderKeepsHistoryAndDropsOnlyDeadDestination() {
        let a = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        let b = TextBlock(kind: .page)
        var cellPage = TextBlock(kind: .page)
        cellPage.isCellPage = true
        let note = UUID()
        let tableID = UUID()
        let cellID = UUID()
        let initial = makeIndex([a, child, b, cellPage])
        var state = DocsNavigationState()
        state.route.path = [a.id, child.id]
        state.history = [
            entry(destination: [a.id, child.id], route: [], note: note,
                  block: child.id, index: initial),
            entry(destination: [a.id], route: [a.id, child.id], note: note,
                  block: a.id, index: initial),
            entry(destination: [], route: [a.id, child.id], note: note,
                  block: child.id, index: initial)
        ]
        state.cells[cellPage.id] = DocsCellOrigin(table: tableID, cell: cellID, path: [a.id])
        state.memory.foldedIDs = [a.id, child.id]
        state.route.folded = [a.id]

        let reordered = makeIndex([b, a, child, cellPage])
        XCTAssertFalse(state.reconcile(with: reordered))
        XCTAssertEqual(state.route.path, [a.id, child.id])
        XCTAssertEqual(state.history.map(\.destination), [[a.id, child.id], [a.id], []])
        XCTAssertEqual(state.cells[cellPage.id]?.path, [a.id])
        XCTAssertEqual(state.cells[cellPage.id]?.table, tableID)
        XCTAssertEqual(state.cells[cellPage.id]?.cell, cellID)
        XCTAssertEqual(state.memory.foldedIDs, [a.id, child.id])
        // reveal() expands the active child's ancestors, independent of outline memory.
        XCTAssertTrue(state.route.folded.isEmpty)
        XCTAssertTrue(state.memory.foldedIDs.contains(a.id))

        let childDeleted = makeIndex([b, a, cellPage])
        XCTAssertTrue(state.reconcile(with: childDeleted))
        XCTAssertEqual(state.route.path, [a.id])
        XCTAssertEqual(state.history.map(\.destination), [[a.id], []])
        XCTAssertEqual(state.cells[cellPage.id]?.path, [a.id])
    }

    @MainActor
    func testCellOriginPathFollowsContainingPageReparentAndDeletion() {
        let b = TextBlock(kind: .page)
        let a = TextBlock(kind: .page, depth: 1)
        let c = TextBlock(kind: .page)
        var cellPage = TextBlock(kind: .page)
        cellPage.isCellPage = true
        let tableID = UUID()
        let cellID = UUID()
        let initial = makeIndex([b, a, cellPage])
        var state = DocsNavigationState()
        state.cells[cellPage.id] = DocsCellOrigin(table: tableID, cell: cellID, path: [b.id, a.id])
        XCTAssertFalse(state.reconcile(with: initial))
        XCTAssertEqual(state.cells[cellPage.id]?.path, [b.id, a.id])

        let moved = makeIndex([b, c, a, cellPage])
        XCTAssertFalse(state.reconcile(with: moved))
        XCTAssertEqual(state.cells[cellPage.id]?.path, [c.id, a.id])
        XCTAssertEqual(state.cells[cellPage.id]?.table, tableID)
        XCTAssertEqual(state.cells[cellPage.id]?.cell, cellID)

        let containingDeleted = makeIndex([b, c, cellPage])
        XCTAssertFalse(state.reconcile(with: containingDeleted))
        XCTAssertEqual(state.cells[cellPage.id]?.path, [c.id])

        let cellDeleted = makeIndex([b, c])
        XCTAssertFalse(state.reconcile(with: cellDeleted))
        XCTAssertNil(state.cells[cellPage.id])
        XCTAssertTrue(state.cells.isEmpty)
    }

    @MainActor
    func testFoldedParentDeletionClearsOnlyDeadFoldMemory() {
        let old = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        let other = TextBlock(kind: .page)
        let initial = makeIndex([old, child, other])
        var state = DocsNavigationState()
        state.route.path = [old.id, child.id]
        state.memory.foldedIDs = [old.id, child.id, other.id]
        state.route.folded = [old.id, other.id]
        XCTAssertFalse(state.reconcile(with: initial))
        XCTAssertEqual(state.memory.foldedIDs, [old.id, child.id, other.id])
        // Only the unrelated branch remains folded while the child is open.
        XCTAssertEqual(state.route.folded, [other.id])
        XCTAssertTrue(state.memory.foldedIDs.contains(old.id))

        let promoted = child.movedToDocumentRoot()
        let oldDeleted = makeIndex([promoted, other])
        XCTAssertFalse(state.reconcile(with: oldDeleted))
        XCTAssertEqual(state.route.path, [child.id])
        XCTAssertEqual(state.memory.foldedIDs, [child.id, other.id])
        XCTAssertEqual(state.route.folded, [other.id])
    }

    @MainActor
    func testDuplicateTitlesAndSeparatePaneStatesStayIndependent() {
        let first = TextBlock(kind: .page)
        let second = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        let noteA = UUID()
        let noteB = UUID()
        let index = TextBlockIndex("Shared\nShared\nShared", saved: [first, second, child])
        XCTAssertEqual(index.blocks.map(\.id), [first.id, second.id, child.id])

        var stateA = DocsNavigationState()
        stateA.route.path = [first.id]
        stateA.history = [entry(destination: [first.id], route: [], note: noteA,
                                block: first.id, index: index)]
        var stateB = DocsNavigationState()
        stateB.route.path = [second.id, child.id]
        stateB.history = [entry(destination: [second.id, child.id], route: [second.id],
                                note: noteB, block: child.id, index: index)]
        var cache = DocsNavigationCache()
        cache[noteA] = stateA
        cache[noteB] = stateB

        let moved = TextBlockIndex("Shared\nShared\nShared", saved: [first, child, second])
        XCTAssertEqual(moved.blocks.map(\.id), [first.id, child.id, second.id])
        var savedB = cache[noteB]!
        XCTAssertFalse(savedB.reconcile(with: moved))
        XCTAssertEqual(savedB.route.path, [first.id, child.id])
        XCTAssertEqual(savedB.history.map(\.destination), [[first.id, child.id]])
        cache[noteB] = savedB

        let savedA = cache[noteA]!
        XCTAssertEqual(savedA.route.path, [first.id])
        XCTAssertEqual(savedA.history.map(\.destination), [[first.id]])
        XCTAssertEqual(savedA.history.first?.position.note, noteA)
        XCTAssertEqual(cache[noteB]?.history.first?.position.note, noteB)
    }

    func testFindStateRemainsPreservedAndQuickOpenIsNotPartOfNavigationState() {
        let page = TextBlock(kind: .page)
        let index = makeIndex([page])
        var options = DocsFindOptions()
        options.matchCase = true
        options.wholeWords = true
        options.pageOnly = true
        var state = DocsNavigationState()
        state.find = DocsFindState(query: "Exact query", replacement: "Replace",
                                   match: 5, options: options)
        XCTAssertFalse(state.reconcile(with: index))
        XCTAssertEqual(state.find.query, "Exact query")
        XCTAssertEqual(state.find.replacement, "Replace")
        XCTAssertEqual(state.find.match, 5)
        XCTAssertEqual(state.find.options, options)

        state.find.query = "   \n"
        XCTAssertFalse(state.reconcile(with: index))
        XCTAssertEqual(state.find.match, 0)
        XCTAssertEqual(state.find.replacement, "Replace")
        XCTAssertEqual(state.find.options, options)
    }
}
