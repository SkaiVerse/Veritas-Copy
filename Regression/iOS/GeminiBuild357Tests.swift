import XCTest
import DocumentModel
@testable import Veritas

final class GeminiBuild357Tests: XCTestCase {
    func testG27CalendarWindowStartsAtTodayPrependsWithAnchorAndAvoidsDuplicates() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let jan1 = TextNoteDay(try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T12:00:00Z")), zone: zone)
        var window = DocsCalendarWindow.initial(today: jan1, forwardDays: 6, zone: zone)

        XCTAssertEqual(window.startDay, jan1)
        XCTAssertEqual(window.days.first, jan1)
        XCTAssertEqual(window.days.count, 7)
        XCTAssertEqual(Set(window.days).count, window.days.count)
        XCTAssertEqual(window.days.last?.key, "2027-01-07")

        let anchor = try XCTUnwrap(window.revealPrevious(count: 7, zone: zone))
        XCTAssertEqual(anchor, jan1)
        XCTAssertEqual(window.days.first?.key, "2026-12-25")
        XCTAssertEqual(window.days.last?.key, "2027-01-07")
        XCTAssertEqual(window.days.count, 14)
        XCTAssertEqual(Set(window.days).count, 14)

        // Nearby navigation keeps revealed history and avoids duplicates.
        let jan10 = try XCTUnwrap(jan1.adding(days: 9, zone: zone))
        window.ensureVisible(jan10, zone: zone)
        XCTAssertEqual(window.days.first?.key, "2026-12-25")
        XCTAssertEqual(window.days.last?.key, "2027-01-10")
        XCTAssertEqual(Set(window.days).count, window.days.count)

        // Far jump resets cleanly around the chosen civil date.
        let jun15 = TextNoteDay(try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-06-15T12:00:00Z")), zone: zone)
        window.ensureVisible(jun15, zone: zone)
        XCTAssertEqual(window.startDay, jun15)
        XCTAssertEqual(window.days.first, jun15)
        XCTAssertEqual(window.days.count, 7)

        // Refreshing midnight Today keeps already-revealed previous days.
        let jun16 = try XCTUnwrap(jun15.adding(days: 1, zone: zone))
        _ = window.revealPrevious(count: 2, zone: zone)
        window.refreshToday(jun16, zone: zone)
        XCTAssertEqual(window.days.first?.key, "2027-06-13")
        XCTAssertTrue(window.days.contains(jun16))
        XCTAssertEqual(Set(window.days).count, window.days.count)
    }

    func testG27CalendarWindowHandlesDSTAndTimezoneSkippedDates() throws {
        // Pacific/Apia skipped 2011-12-30 when crossing the International Date Line.
        let apia = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        let dec29 = try XCTUnwrap(ISO8601DateFormatter().date(from: "2011-12-29T12:00:00-10:00"))
        let start = TextNoteDay(dec29, zone: apia)
        XCTAssertEqual(start.key, "2011-12-29")

        var window = DocsCalendarWindow.initial(today: start, forwardDays: 3, zone: apia)
        XCTAssertFalse(window.days.contains(where: { $0.key == "2011-12-30" }))
        XCTAssertEqual(Set(window.days).count, window.days.count)
        XCTAssertTrue(window.days.contains(where: { $0.key == "2011-12-31" }))

        // Spring-forward day in America/New_York advances by civil date without duplicates.
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let mar13 = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-03-13T12:00:00-05:00"))
        let dstWindow = DocsCalendarWindow.initial(today: TextNoteDay(mar13, zone: ny), forwardDays: 3, zone: ny)
        XCTAssertEqual(dstWindow.days.map(\.key), ["2027-03-13", "2027-03-14", "2027-03-15", "2027-03-16"])
    }

    func testG28TaskListPresentationHandlesEmbeddedAndEmptyStates() {
        XCTAssertTrue(DocsTaskListPresentation.showsDismissButton(embedded: false))
        XCTAssertFalse(DocsTaskListPresentation.showsDismissButton(embedded: true))
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: true, matchCount: 0, groupCount: 0, skipped: 1, hasError: true, hasDestinations: true),
            .loading
        )
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: false, matchCount: 0, groupCount: 0, skipped: 1, hasError: false, hasDestinations: true),
            .incomplete
        )
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: false, matchCount: 0, groupCount: 0, skipped: 0, hasError: true, hasDestinations: false),
            .incomplete
        )
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: false, matchCount: 0, groupCount: 0, skipped: 0, hasError: false, hasDestinations: false),
            .noDestinations
        )
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: false, matchCount: 0, groupCount: 0, skipped: 0, hasError: false, hasDestinations: true),
            .emptyWithAdd
        )
        XCTAssertEqual(
            DocsTaskListPresentation.emptyState(loading: false, matchCount: 1, groupCount: 0, skipped: 1, hasError: false, hasDestinations: true),
            .none
        )
    }

    func testG29DailyNotesPresentationHandlesEmbeddedPreviewsAndDuplicates() throws {
        XCTAssertTrue(DocsDailyNotesPresentation.showsDismissButton(embedded: false))
        XCTAssertFalse(DocsDailyNotesPresentation.showsDismissButton(embedded: true))
        XCTAssertNil(DocsDailyNotesPresentation.previewExcerpt(nil))

        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = TextNoteDay(Date(timeIntervalSince1970: 1_798_761_600), zone: utc)
        var blankDoc = VeritasDocument(title: "   ", layoutMode: .textDocument, paperColor: .white)
        blankDoc.dailyDate = day
        let blankCard = NoteCardSummary(from: blankDoc)
        let folders = DocsFolders(DocsFolderSource(), notes: [blankCard])
        XCTAssertEqual(
            DocsDailyNotesPresentation.noteRowTitle(blankCard, day: day, duplicateCount: 1, folders: folders),
            "Daily Note · \(day.key)"
        )
        let dupLabel = DocsDailyNotesPresentation.noteRowTitle(blankCard, day: day, duplicateCount: 2, folders: folders)
        XCTAssertTrue(dupLabel.contains(String(blankCard.id.uuidString.prefix(6))))
    }

    func testG30GalleryReorderMovesSevenStableIDsAndEnforcesLocksAndRevision() throws {
        let ids = (0..<7).map { _ in UUID() }
        // Move #5 (index 4) before #2 (index 1) -> [1, 5, 2, 3, 4, 6, 7].
        let moved = try XCTUnwrap(DocsGalleryReorder.applyMove(ids: ids, moving: ids[4], target: ids[1]))
        XCTAssertEqual(moved, [ids[0], ids[4], ids[1], ids[2], ids[3], ids[5], ids[6]])
        // Reject self-move, missing ID, and duplicate IDs.
        XCTAssertNil(DocsGalleryReorder.applyMove(ids: ids, moving: ids[1], target: ids[1]))
        XCTAssertNil(DocsGalleryReorder.applyMove(ids: ids, moving: UUID(), target: ids[1]))
        XCTAssertNil(DocsGalleryReorder.applyMove(ids: [ids[0], ids[0], ids[1]], moving: ids[0], target: ids[1]))

        var collection = VeritasCollection(name: "Gallery Test")
        let galleryView = CollectionSavedView(name: "Gallery", layout: .gallery)
        var tableView = CollectionSavedView(name: "Table", layout: .table)
        collection.views = [galleryView, tableView]
        XCTAssertNil(DocsGalleryReorder.lockReason(view: galleryView, connectedViews: collection.views))

        // Sort or filter in a connected view locks manual reordering.
        let field = CollectionField(name: "Title", kind: .text)
        tableView.configuration.sorts = [CollectionSort(field.id, ascending: true)]
        XCTAssertNotNil(DocsGalleryReorder.lockReason(view: galleryView, connectedViews: [galleryView, tableView]))
        tableView.configuration.sorts = []
        tableView.configuration.filters = [CollectionFilter(field.id, .isPresent)]
        XCTAssertNotNil(DocsGalleryReorder.lockReason(view: galleryView, connectedViews: [galleryView, tableView]))
        tableView.configuration.filters = []
        XCTAssertNil(DocsGalleryReorder.lockReason(view: galleryView, connectedViews: [galleryView, tableView]))

        // Drop resolution enforces lock, local session, matching revision/view/collection.
        let r1 = CollectionRecord(values: [:])
        let r2 = CollectionRecord(values: [:])
        collection.records = [r1, r2]
        let source = CollectionCardSource(item: collection, viewID: galleryView.id, recordID: r1.id, column: nil)
        let target = CollectionCardSource(item: collection, viewID: galleryView.id, recordID: r2.id, column: nil)
        XCTAssertEqual(
            DocsGalleryReorder.resolveDrop(source: source, target: target, local: true, lockReason: nil, fromIndex: 4, toIndex: 1),
            .reorder(before: true)
        )
        XCTAssertEqual(
            DocsGalleryReorder.resolveDrop(source: source, target: target, local: true, lockReason: "Sorted", fromIndex: 4, toIndex: 1),
            .reject
        )
        XCTAssertEqual(
            DocsGalleryReorder.resolveDrop(source: source, target: target, local: false, lockReason: nil, fromIndex: 4, toIndex: 1),
            .reject
        )
        let staleCollection = VeritasCollection(id: collection.id, name: collection.name, fields: collection.fields,
                                                records: collection.records, views: collection.views)
        XCTAssertNotEqual(staleCollection.revision, collection.revision)
        let staleTarget = CollectionCardSource(item: staleCollection, viewID: galleryView.id, recordID: r2.id, column: nil)
        XCTAssertEqual(
            DocsGalleryReorder.resolveDrop(source: source, target: staleTarget, local: true, lockReason: nil, fromIndex: 0, toIndex: 1),
            .reject
        )
    }

    @MainActor
    func testG31FieldEditorRequestsInitialFocusOnlyForNewFields() {
        XCTAssertTrue(DocsFieldEditor.requestsInitialNameFocus(isNew: true))
        XCTAssertFalse(DocsFieldEditor.requestsInitialNameFocus(isNew: false))
    }
}
