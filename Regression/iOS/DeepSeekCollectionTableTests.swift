import XCTest
import SwiftUI
import UIKit
import DocumentModel
@testable import Veritas

/// Build 357 D13: direct checkbox toggle in the inline Collection table and the
/// single continuous low-contrast grid. These tests exercise the shared action and
/// gate seams plus real store commits. SwiftUI pixels and device input stay unverified
/// outside Apple tooling.
final class DeepSeekCollectionTableTests: XCTestCase {
    @MainActor
    private final class CommitSpy {
        var edits: [CollectionEdit] = []
        var revisions: [UUID] = []
        var failure: Error?

        func commit(_ edit: CollectionEdit, _ revision: UUID) async throws {
            edits.append(edit)
            revisions.append(revision)
            if let failure { throw failure }
        }
    }

    private func fixture() -> (item: VeritasCollection, title: CollectionField, done: CollectionField,
                               first: CollectionRecord, second: CollectionRecord) {
        let title = CollectionField(name: "Title", kind: .text)
        let done = CollectionField(name: "Done", kind: .checkbox)
        let first = CollectionRecord(values: [title.id: .text("Alpha")], pageText: "Alpha")
        let second = CollectionRecord(values: [title.id: .text("Beta"), done.id: .checkbox(true)], pageText: "Beta")
        let item = VeritasCollection(name: "Grid", fields: [title, done], records: [first, second])
        return (item, title, done, first, second)
    }

    func testAccessibilityTextUsesFieldTypeForUnsetAndSetCheckboxes() {
        let done = CollectionField(name: "Done", kind: .checkbox)
        let title = CollectionField(name: "Title", kind: .text)
        XCTAssertEqual(DocsCollectionCheckboxActions.accessibilityText(done, nil), "Unchecked")
        XCTAssertEqual(DocsCollectionCheckboxActions.accessibilityText(done, .checkbox(false)), "Unchecked")
        XCTAssertEqual(DocsCollectionCheckboxActions.accessibilityText(done, .checkbox(true)), "Checked")
        XCTAssertEqual(DocsCollectionCheckboxActions.accessibilityText(title, nil), "Empty")
        XCTAssertEqual(DocsCollectionCheckboxActions.accessibilityText(title, .text("Alpha")), "Alpha")
        XCTAssertFalse(DocsCollectionCheckboxActions.isChecked(nil))
        XCTAssertFalse(DocsCollectionCheckboxActions.isChecked(.checkbox(false)))
        XCTAssertTrue(DocsCollectionCheckboxActions.isChecked(.checkbox(true)))
    }

    @MainActor
    func testUnsetCheckboxTogglesToCheckedWithOneCapturedRowFieldAndRevision() async throws {
        let (item, title, done, first, second) = fixture()
        let spy = CommitSpy()
        try await DocsCollectionCheckboxActions.toggle(item: item, recordID: first.id, fieldID: done.id) {
            try await spy.commit($0, $1)
        }
        XCTAssertEqual(spy.edits.count, 1)
        XCTAssertEqual(spy.revisions, [item.revision])
        guard case .changeRecord(let next) = try XCTUnwrap(spy.edits.first) else {
            return XCTFail("Expected a single changeRecord edit")
        }
        XCTAssertEqual(next.id, first.id)
        XCTAssertEqual(next.values[done.id], .checkbox(true))
        XCTAssertEqual(next.values[title.id], .text("Alpha"))
        XCTAssertEqual(next.pageText, "Alpha")
        XCTAssertNotEqual(next.id, second.id)
        // The source item is a value snapshot and stays untouched.
        XCTAssertNil(item.records.first { $0.id == first.id }?.values[done.id])
    }

    @MainActor
    func testClearIsASeparateActionAndPreservesOtherValues() async throws {
        let (item, title, done, first, second) = fixture()
        let spy = CommitSpy()
        try await DocsCollectionCheckboxActions.clear(item: item, recordID: second.id, fieldID: done.id) {
            try await spy.commit($0, $1)
        }
        XCTAssertEqual(spy.edits.count, 1)
        XCTAssertEqual(spy.revisions, [item.revision])
        guard case .changeRecord(let next) = try XCTUnwrap(spy.edits.first) else {
            return XCTFail("Expected a single changeRecord edit")
        }
        XCTAssertEqual(next.id, second.id)
        XCTAssertNil(next.values[done.id])
        XCTAssertEqual(next.values[title.id], .text("Beta"))
        XCTAssertEqual(next.pageText, "Beta")
        XCTAssertEqual(item.records.first { $0.id == second.id }?.values[done.id], .checkbox(true))
        // Clearing the unset row never removes another row or field.
        guard case .changeRecord(let untouched) = try DocsCollectionCheckboxActions.clearEdit(
            item: item, recordID: first.id, fieldID: done.id) else {
            return XCTFail("Expected a changeRecord edit")
        }
        XCTAssertEqual(untouched.values[title.id], .text("Alpha"))
        XCTAssertNil(untouched.values[done.id])
    }

    func testToggleEditRejectsNonCheckboxFieldsAndMissingRows() throws {
        let (item, title, done, first, _) = fixture()
        XCTAssertThrowsError(try DocsCollectionCheckboxActions.toggleEdit(
            item: item, recordID: first.id, fieldID: title.id)) { error in
            guard let editError = error as? CollectionEditError, case .missing = editError else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertThrowsError(try DocsCollectionCheckboxActions.clearEdit(
            item: item, recordID: first.id, fieldID: title.id)) { error in
            guard let editError = error as? CollectionEditError, case .missing = editError else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertThrowsError(try DocsCollectionCheckboxActions.toggleEdit(
            item: item, recordID: UUID(), fieldID: done.id)) { error in
            guard let editError = error as? CollectionEditError, case .missing = editError else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    @MainActor
    func testCancelledSaveNeverInvokesCommit() async {
        let (item, _, done, first, _) = fixture()
        let spy = CommitSpy()
        let outcome = await Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await DocsCollectionCheckboxActions.toggle(item: item, recordID: first.id, fieldID: done.id) {
                    try await spy.commit($0, $1)
                }
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        XCTAssertTrue(outcome)
        XCTAssertTrue(spy.edits.isEmpty)
        XCTAssertTrue(spy.revisions.isEmpty)
    }

    @MainActor
    func testFailedCommitPropagatesForFailureMessageAndKeepsOneCall() async {
        let (item, _, done, first, _) = fixture()
        let spy = CommitSpy()
        spy.failure = CollectionStoreError.staleRevision(item.id)
        do {
            try await DocsCollectionCheckboxActions.toggle(item: item, recordID: first.id, fieldID: done.id) {
                try await spy.commit($0, $1)
            }
            XCTFail("Expected stale revision failure")
        } catch CollectionStoreError.staleRevision(let id) {
            XCTAssertEqual(id, item.id)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        XCTAssertEqual(spy.edits.count, 1)
        XCTAssertEqual(spy.revisions, [item.revision])
    }

    func testGateBlocksRapidTapsUntilRefreshOrFailure() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        var gate = DocsCollectionCheckboxGate()
        XCTAssertFalse(gate.isBusy(revision: first))
        XCTAssertTrue(gate.begin(revision: first))
        XCTAssertTrue(gate.isBusy(revision: first))
        // A second tap before the shown revision advances is ignored.
        XCTAssertFalse(gate.begin(revision: first))
        // Success leaves the gate closed until the caller publishes the next revision.
        gate.reconcile(revision: second)
        XCTAssertFalse(gate.isBusy(revision: second))
        XCTAssertTrue(gate.begin(revision: second))
        XCTAssertTrue(gate.isBusy(revision: second))
        gate.reconcile(revision: second)
        XCTAssertTrue(gate.isBusy(revision: second))
        // Failure or cancellation releases the same revision for a retry.
        gate.finish(revision: second)
        XCTAssertFalse(gate.isBusy(revision: second))
        XCTAssertTrue(gate.begin(revision: second))
        // A newer shown revision may start a fresh write.
        XCTAssertTrue(gate.begin(revision: third))
        XCTAssertTrue(gate.isBusy(revision: third))
        XCTAssertFalse(gate.isBusy(revision: second))
    }

    @MainActor
    func testStoreCommitAdvancesRevisionAndRejectsStaleCheckboxWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let (seed, title, done, first, _) = fixture()
        let item = try await store.collections.create(seed)
        let toggle = try DocsCollectionCheckboxActions.toggleEdit(item: item, recordID: first.id, fieldID: done.id)
        let firstSession = try await CollectionEditingSession(item).committing(toggle, to: store.collections)
        XCTAssertNotEqual(firstSession.item.revision, item.revision)
        let saved = try XCTUnwrap(firstSession.item.records.first { $0.id == first.id })
        XCTAssertEqual(saved.values[done.id], .checkbox(true))
        XCTAssertEqual(saved.values[title.id], .text("Alpha"))
        XCTAssertEqual(saved.pageText, "Alpha")

        // Editing from the pre-commit snapshot must fail with the store's stale revision.
        let stale = try DocsCollectionCheckboxActions.clearEdit(item: item, recordID: first.id, fieldID: done.id)
        do {
            _ = try await CollectionEditingSession(item).committing(stale, to: store.collections)
            XCTFail("Expected stale revision")
        } catch CollectionStoreError.staleRevision(let id) {
            XCTAssertEqual(id, item.id)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        let reloaded = try await store.collections.load(id: item.id)
        XCTAssertEqual(reloaded.revision, firstSession.item.revision)
        XCTAssertEqual(reloaded.records.first { $0.id == first.id }?.values[done.id], .checkbox(true))

        // The separate Clear action removes only the checkbox key.
        let clear = try DocsCollectionCheckboxActions.clearEdit(
            item: firstSession.item, recordID: first.id, fieldID: done.id)
        let cleared = try await CollectionEditingSession(firstSession.item).committing(clear, to: store.collections)
        let clearedRow = try XCTUnwrap(cleared.item.records.first { $0.id == first.id })
        XCTAssertNil(clearedRow.values[done.id])
        XCTAssertEqual(clearedRow.values[title.id], .text("Alpha"))

        // Toggling an unset checkbox writes checked, not a blank subtraction.
        let fromUnset = try DocsCollectionCheckboxActions.toggleEdit(
            item: cleared.item, recordID: first.id, fieldID: done.id)
        let checked = try await CollectionEditingSession(cleared.item).committing(fromUnset, to: store.collections)
        XCTAssertEqual(checked.item.records.first { $0.id == first.id }?.values[done.id], .checkbox(true))
        XCTAssertEqual(checked.item.records.first { $0.id == first.id }?.values[title.id], .text("Alpha"))
    }
}
