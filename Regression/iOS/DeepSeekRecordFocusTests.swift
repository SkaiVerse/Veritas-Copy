import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

/// Build 357 D14 (E03 CL-99 CL-100 CL-101 CL-109 CL-111 CL-112):
/// presenting-page focus handoff for Add Field / Edit Title popovers.
/// These exercise the deterministic ownership state and restore guard only;
/// finger tap, Pencil/Scribble, hardware keyboard and iPad popover presentation
/// remain physical-device checks.
final class DeepSeekRecordFocusTests: XCTestCase {
    func testAddFieldReleasesOnlyFocusedTitleAndRestoresSameRecord() {
        let record = UUID()
        let title = UUID()
        var owner = DocsRecordFocusOwner()
        // A body field or another pane owning input never gets its focus taken.
        XCTAssertFalse(owner.begin(presenter: .addField, recordID: record,
                                   titleFieldID: title, titleFocused: false))
        XCTAssertFalse(owner.isSuspended)
        XCTAssertNil(owner.suspendedPresenter)
        XCTAssertNil(owner.suspendedRecordID)
        XCTAssertFalse(owner.end(presenter: .addField, recordID: record,
                                 titleFieldID: title, canRestore: true))

        // The active title releases ownership when the popover presents.
        XCTAssertTrue(owner.begin(presenter: .addField, recordID: record,
                                  titleFieldID: title, titleFocused: true))
        XCTAssertTrue(owner.isSuspended)
        XCTAssertEqual(owner.suspendedPresenter, DocsRecordFocusOwner.Presenter.addField)
        XCTAssertEqual(owner.suspendedRecordID, record)
        // A re-entrant or nested presentation cannot replace the active owner.
        XCTAssertFalse(owner.begin(presenter: .editTitle, recordID: record,
                                   titleFieldID: title, titleFocused: true))
        // Another popover's dismissal does not clear the Add Field suspension.
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: record,
                                 titleFieldID: title, canRestore: true))
        XCTAssertTrue(owner.isSuspended)

        // Both Cancel and Add/Save end through the same restore point.
        XCTAssertTrue(owner.end(presenter: .addField, recordID: record,
                                titleFieldID: title, canRestore: true))
        XCTAssertFalse(owner.isSuspended)
        XCTAssertFalse(owner.end(presenter: .addField, recordID: record,
                                 titleFieldID: title, canRestore: true))
    }

    func testEditTitleRestoresAfterCancelOrSaveAndRejectsChangedTitle() {
        let record = UUID()
        let title = UUID()
        let otherField = UUID()
        var owner = DocsRecordFocusOwner()
        XCTAssertTrue(owner.begin(presenter: .editTitle, recordID: record,
                                  titleFieldID: title, titleFocused: true))
        // Cancel or Save dismisses the same popover for the same title.
        XCTAssertTrue(owner.end(presenter: .editTitle, recordID: record,
                                titleFieldID: title, canRestore: true))

        XCTAssertTrue(owner.begin(presenter: .editTitle, recordID: record,
                                  titleFieldID: title, titleFocused: true))
        // Deleting or retyping the title field must not restore focus to a gone field.
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: record,
                                 titleFieldID: nil, canRestore: true))
        XCTAssertFalse(owner.isSuspended)

        XCTAssertTrue(owner.begin(presenter: .editTitle, recordID: record,
                                  titleFieldID: title, titleFocused: true))
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: record,
                                 titleFieldID: otherField, canRestore: true))
        XCTAssertFalse(owner.isSuspended)
        // A non-title record still has no title field to release or restore.
        XCTAssertFalse(owner.begin(presenter: .editTitle, recordID: record,
                                   titleFieldID: nil, titleFocused: true))
        XCTAssertFalse(owner.isSuspended)
    }

    func testRestoreGuardRejectsFailedInactiveOrStaleRecord() {
        let record = UUID()
        let other = UUID()
        XCTAssertTrue(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: record, recordID: record, failedOpen: nil))
        XCTAssertTrue(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: record, recordID: record, failedOpen: other))
        // No session yet or a different live session (page switch / stale record).
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: nil, recordID: record, failedOpen: nil))
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: other, recordID: record, failedOpen: nil))
        // Failed open for this record, saving, discard alert or delete confirmation.
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: record, recordID: record, failedOpen: record))
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: true, exiting: false, deleting: false,
            sessionID: record, recordID: record, failedOpen: nil))
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: true, deleting: false,
            sessionID: record, recordID: record, failedOpen: nil))
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: true,
            sessionID: record, recordID: record, failedOpen: nil))
    }

    @MainActor
    func testDirtyDraftPageSwitchAndStaleSessionNeverRestoreWrongRecord() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let first = CollectionRecord(values: [title.id: .text("First")], pageText: "First")
        let second = CollectionRecord(values: [title.id: .text("Second")], pageText: "Second")
        let item = VeritasCollection(name: "Focus", fields: [title], records: [first, second])
        let snapshot = try await CollectionTablePresentation.make(item, view: item.views[0], savedRecord: nil)
        let page = try XCTUnwrap(CollectionRecordPage(item: item, record: first, snapshot: snapshot))
        var draft = DocsRecordDraft(page)
        XCTAssertFalse(draft.dirty)
        let recordID = draft.record.id
        var owner = DocsRecordFocusOwner()
        XCTAssertTrue(owner.begin(presenter: .addField, recordID: recordID,
                                  titleFieldID: draft.title?.id, titleFocused: true))

        // Dismissing the popover restores focus without saving or discarding a dirty draft.
        draft.record.values[title.id] = .text("Dirty First")
        XCTAssertTrue(draft.dirty)
        XCTAssertTrue(owner.end(
            presenter: .addField, recordID: draft.record.id, titleFieldID: draft.title?.id,
            canRestore: DocsRecordFocusOwner.canRestore(
                working: false, exiting: false, deleting: false,
                sessionID: recordID, recordID: draft.record.id, failedOpen: nil)))
        XCTAssertTrue(draft.dirty)
        XCTAssertEqual(draft.record.values[title.id], .text("Dirty First"))
        XCTAssertEqual(draft.record.id, recordID)

        // Page switching leaves the old record's suspension behind, even when the
        // next record reuses the same title field ID.
        XCTAssertTrue(owner.begin(presenter: .editTitle, recordID: recordID,
                                  titleFieldID: draft.title?.id, titleFocused: true))
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: second.id,
                                 titleFieldID: draft.title?.id, canRestore: true))
        XCTAssertEqual(owner.suspendedRecordID, recordID)
        // DocsRecordPage.leave explicitly abandons this owner's focus before moving.
        owner.reset()
        XCTAssertFalse(owner.isSuspended)
        draft.move(to: 1)
        XCTAssertEqual(draft.position, 1)
        XCTAssertNotEqual(draft.record.id, recordID)
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: draft.record.id,
                                 titleFieldID: draft.title?.id, canRestore: true))
        XCTAssertTrue(owner.begin(presenter: .editTitle, recordID: recordID,
                                  titleFieldID: draft.title?.id, titleFocused: true))
        owner.reset()
        XCTAssertFalse(owner.end(presenter: .editTitle, recordID: recordID,
                                 titleFieldID: draft.title?.id, canRestore: true))
        // Stale or failed session identity never qualifies for restoration.
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: second.id, recordID: recordID, failedOpen: nil))
        XCTAssertFalse(DocsRecordFocusOwner.canRestore(
            working: false, exiting: false, deleting: false,
            sessionID: recordID, recordID: recordID, failedOpen: recordID))
    }

    func testNestedRecordScopesKeepIndependentFocusOwners() {
        let outer = UUID()
        let outerTitle = UUID()
        let nested = UUID()
        let nestedTitle = UUID()
        var outerOwner = DocsRecordFocusOwner()
        var nestedOwner = DocsRecordFocusOwner()
        XCTAssertTrue(outerOwner.begin(presenter: .addField, recordID: outer,
                                       titleFieldID: outerTitle, titleFocused: true))
        XCTAssertTrue(nestedOwner.begin(presenter: .editTitle, recordID: nested,
                                        titleFieldID: nestedTitle, titleFocused: true))
        // Dismissing the nested popover cannot release or restore the outer record.
        XCTAssertTrue(nestedOwner.end(presenter: .editTitle, recordID: nested,
                                      titleFieldID: nestedTitle, canRestore: true))
        XCTAssertTrue(outerOwner.isSuspended)
        XCTAssertFalse(outerOwner.end(presenter: .addField, recordID: nested,
                                      titleFieldID: nestedTitle, canRestore: true))
        XCTAssertTrue(outerOwner.isSuspended)
        // Two records in one Collection can use the very same title field ID.
        XCTAssertFalse(outerOwner.end(presenter: .addField, recordID: nested,
                                      titleFieldID: outerTitle, canRestore: true))
        XCTAssertEqual(outerOwner.suspendedRecordID, outer)
        XCTAssertTrue(outerOwner.end(presenter: .addField, recordID: outer,
                                     titleFieldID: outerTitle, canRestore: true))
    }
}
