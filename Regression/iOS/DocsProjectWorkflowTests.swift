import XCTest
import UIKit
import DocumentModel
@testable import Veritas

/// DA-06 exercises the boundaries between components using disposable disk stores.
/// UI focus, real application termination and native Undo remain device checks.
final class DocsProjectWorkflowTests: XCTestCase {
    @MainActor
    func testChildCaptureReopensByTagAndDayThenExportsOnlyItsEditedRecord() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = VeritasLibraryStore(rootDirectory: root)
        let title = CollectionField(name: "Title", kind: .text)
        let view = CollectionSavedView(name: "Public")
        let row = CollectionRecord(values: [title.id: .text("Original")], pageText: "PRIVATE-BODY")
        let item = try await writer.collections.create(
            VeritasCollection(name: "Projects", fields: [title], records: [row], views: [view]))
        let page = TextBlock(kind: .page), sibling = TextBlock(kind: .page)
        let blocks = [TextBlock(), page, TextBlock(depth: 1), sibling, TextBlock(depth: 1)]
        let body = "Start\nReview\nBudget\nReview\nFORBIDDEN-B"
        var doc = VeritasDocument(title: "Project", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        // Reuse the same saved view in B to catch lookup by Collection instead of placement.
        let first = CollectionReference(collectionID: item.id, viewID: view.id,
                                        placement: .init(.text(index.starts[2])))
        let second = CollectionReference(collectionID: item.id, viewID: view.id,
                                         placement: .init(.text(index.starts[4])))
        try doc.setCollectionReferences([first, second])
        try writer.saveDocument(doc)

        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let monday = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-03-02\"".utf8))
        let tuesday = try XCTUnwrap(monday.adding(days: 1, zone: zone))
        let friday = try XCTUnwrap(monday.adding(days: 4, zone: zone))
        let details = TextBlockTask(scheduled: monday.date(in: zone), due: friday.date(in: zone),
                                    reminder: tuesday.date(in: zone))
        let capture = DocsCapture(kind: .task, text: "Review invoice #project", details: details)
        let result = try capture.append(to: doc, snapshot: DocsCapture.snapshot(doc), page: page.id)
        try writer.saveDocument(result.note)

        let reader = VeritasLibraryStore(rootDirectory: root)
        let reopened = try reader.loadDocument(id: doc.id)
        let card = NoteCardSummary(from: reopened)
        let scan = try DocsTaskScan.scan([card, card], previous: .init(), live: [:]) {
            try reader.loadDocument(id: $0)
        }
        XCTAssertEqual(scan.failed, 0)
        XCTAssertEqual(scan.reads, 1)
        let rows = try XCTUnwrap(scan.entries[doc.id]).rows
        XCTAssertEqual(rows.map(\.blockID), [result.blockID])
        for (day, label) in [(monday, "Scheduled"), (tuesday, "Reminder"), (friday, "Due")] {
            let events = DocsPlannedTask.on(day, rows: rows, zone: zone)
            XCTAssertEqual(events.map(\.badges), [[label]])
            XCTAssertEqual(events.first?.row.blockID, result.blockID)
        }

        var quick = DocsQuickIndex()
        quick.add(reopened, folder: "Work")
        let hit = try XCTUnwrap(quick.rows.first { $0.matches("Work Review #project") })
        guard case .tag(let location) = hit.target else { return XCTFail("Expected task tag") }
        XCTAssertEqual(location.block, result.blockID)
        let snap = try DocsCapture.snapshot(reopened)
        let options = DocsFindOptions(pageOnly: true)
        let links = DocsFindRecords.placements(reopened, snapshot: snap, options: options, page: page.id)
        XCTAssertEqual(links.map(\.link.id), [first.id])
        XCTAssertEqual(DocsFindRecords.placements(reopened, snapshot: snap, options: options,
                                                page: sibling.id).map(\.link.id), [second.id])

        let current = try await reader.collections.load(id: item.id)
        let record = try XCTUnwrap(CollectionRecordPage(item: current, searchID: row.id))
        var draft = DocsRecordDraft(record)
        draft.record.values[title.id] = .text("Approved")
        let saved = try await CollectionEditingSession(current).committing(draft.edit(), to: reader.collections)
        let finalStore = VeritasLibraryStore(rootDirectory: root)
        let latest = try await finalStore.collections.load(id: item.id)
        XCTAssertEqual(latest.revision, saved.item.revision)
        XCTAssertEqual(latest.records.map(\.id), [row.id])
        XCTAssertEqual(latest.records.first?.pageText, "PRIVATE-BODY")
        let finalDoc = try finalStore.loadDocument(id: doc.id)
        XCTAssertEqual(finalDoc, reopened)
        let source = try XCTUnwrap(DocsExportSource(document: finalDoc, snapshot: DocsCapture.snapshot(finalDoc),
                                                    route: DocsPageRoute(path: [page.id])))
        let settings = DocsExportOptions(scope: .activePage, includeCollectionPreviews: true)
        let refs: [CollectionReference] = source.fragments(settings, includeSubpages: false).compactMap {
            if case .collection(let link, _) = $0 { return link }
            return nil
        }
        XCTAssertEqual(refs.map(\.id), [first.id])
        let previews = try await DocsExportRows.load(refs, store: finalStore.collections)
        let export = DocsExportPayload(source: source, options: settings, includeSubpages: false, previews: previews)
        for text in [export.text(.plain), export.text(.html), export.text(.markdown)] {
            XCTAssertTrue(text.contains("Review invoice"))
            XCTAssertEqual(text.components(separatedBy: "Approved").count, 2)
            for forbidden in ["Original", "PRIVATE-BODY", "FORBIDDEN-B"] {
                XCTAssertFalse(text.contains(forbidden), forbidden)
            }
        }
    }

    @MainActor
    func testTagNavigationFlushesOnlyOriginAndRejectsAStaleTargetInEitherPane() throws {
        let block = TextBlock()
        var target = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "#project")
        target.textBlocks = [block]
        let tag = DocsTagLocation(note: target.id, block: block.id, legacyRow: nil, key: "project", ordinal: 0)
        let source = VeritasDocument(layoutMode: .textDocument)
        for layout in [CanvasLayoutMode.seamless, .singlePage, .whiteboard, .textDocument] {
            let peer = VeritasDocument(layoutMode: layout)
            for role in [SplitPaneRole.primary, .secondary] {
                let left = role == .primary ? source : peer
                let right = role == .secondary ? source : peer
                var events = [String]()
                @MainActor func navigate(_ loaded: VeritasDocument) throws {
                    try DocsNavigationTransaction.run(
                        .tag(role, tag), primary: left.id, secondary: right.id,
                        current: { $0 == .primary ? left : right },
                        load: { id in XCTAssertEqual(id, target.id); return loaded },
                        flush: { side, outgoing in
                            XCTAssertEqual(side, role)
                            XCTAssertEqual(outgoing.id, source.id)
                            events.append("flush")
                            return true
                        },
                        save: { XCTAssertEqual($0.id, source.id); events.append("save") },
                        publish: { XCTAssertEqual($0?.id, target.id); events.append("publish") })
                }
                var stale = target
                stale.richBodyPlainText = "#other"
                XCTAssertThrowsError(try navigate(stale))
                XCTAssertTrue(events.isEmpty)
                try navigate(target)
                XCTAssertEqual(events, ["flush", "save", "publish"])
            }
        }
    }
}
