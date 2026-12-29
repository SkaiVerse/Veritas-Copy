import XCTest
import SwiftUI
import UIKit
import ImageIO
import DocumentModel
@testable import Veritas

final class DocsRecordPageTests: XCTestCase {
    @MainActor
    func testRecordSessionStartsCleanAndReopensStylesAndNestedBody() throws {
        var record = CollectionRecord(pageText: "Page\nChild 🌱")
        let session = try DocsRecordSession(record)
        XCTAssertFalse(session.dirty)
        XCTAssertNil(record.docsBody)
        let rich = NSAttributedString(string: session.document.richBodyPlainText,
            attributes: [.font: UIFont.boldSystemFont(ofSize: 21)])
        session.document.richBodyRTFData = try rich.data(from: NSRange(location: 0, length: rich.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        session.document.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1)]
        XCTAssertTrue(session.dirty)
        record.docsBody = try DocsRecordSession.snapshot(session.document, store: session.store)
        let reopened = try DocsRecordSession(record)
        XCTAssertEqual(reopened.document, session.document)
        XCTAssertNotEqual(reopened.store.rootDirectory, session.store.rootDirectory)
        XCTAssertFalse(reopened.dirty)
        let entries = try FileManager.default.contentsOfDirectory(atPath: reopened.store.notesDirectory.path)
        XCTAssertTrue(entries.isEmpty)
    }
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    // CL-100, build 289. Exercise the actual control used in the property popover.
    @MainActor
    func testRelationPickerUsesActiveCollectionStoreAndOnlyEditsDraft() async throws {
        let library = VeritasLibraryStore(rootDirectory: root)
        let field = CollectionField(name: "Related", kind: .relation)
        let row = CollectionRecord(pageText: "Origin")
        let item = try await library.collections.create(
            VeritasCollection(name: "Projects", fields: [field], records: [row]))
        let page = try XCTUnwrap(CollectionRecordPage(item: item, searchID: row.id))
        var draft = DocsRecordDraft(page)
        let property = DocsRecordProperty(field: field, draft: Binding(get: { draft }, set: { draft = $0 }),
                                          context: DocsRecordContext(store: library, summaries: []),
                                          labels: [:], follow: { _ in XCTFail("Unexpected block navigation") })
        let picker = property.relationField
        let target = CollectionRelation(collectionID: item.id, recordID: row.id)
        let labels = try await picker.store.labels(for: [target])
        XCTAssertEqual(labels[target], .available(collection: "Projects", title: "Origin"))
        picker.record.values[field.id] = .relation([target])
        XCTAssertEqual(draft.record.values[field.id], .relation([target]))
        XCTAssertTrue(draft.dirty)
        let disk = try await library.collections.load(id: item.id)
        XCTAssertEqual(disk, item)
    }

    func testAllLayoutsUseTheSameRecordAndAtomicDraft() async throws {
        let store = VeritasLibraryStore(rootDirectory: root)
        var seed = try DocsCollectionPlacement.starter("Test", layout: .kanban)
        seed.views.append(CollectionSavedView())
        seed.views.append(CollectionSavedView(name: "Cards", layout: .gallery))
        let item = try await store.collections.create(seed)
        let row = item.records[0]
        for view in item.views {
            let result = try await CollectionTablePresentation.make(item, view: view, savedRecord: nil)
            let page = try XCTUnwrap(CollectionRecordPage(item: item, record: row, snapshot: result))
            var draft = DocsRecordDraft(page)
            XCTAssertFalse(draft.dirty)
            draft.update(CollectionField(name: "Cancelled field", kind: .text))
            XCTAssertTrue(draft.dirty)
            draft.move(to: 1)
            XCTAssertEqual(draft.fields, item.fields)
            draft.move(to: 0)
            XCTAssertEqual(draft.record.id, row.id)
            XCTAssertFalse(draft.dirty)
        }
        let page = try XCTUnwrap(CollectionRecordPage(item: item, searchID: row.id))
        var draft = DocsRecordDraft(page)
        let count = CollectionField(name: "Count", kind: .number)
        let check = CollectionField(name: "Checked", kind: .checkbox)
        let day = CollectionField(name: "Date", kind: .date)
        let url = CollectionField(name: "Link", kind: .url)
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [.init(name: "One"), .init(name: "Two")])
        var links = CollectionField(name: "Links", kind: .relation)
        links.docsIncomingName = "Incoming"
        for field in [count, check, day, url, tags, links] { draft.update(field) }
        draft.record.values[item.fields[0].id] = .text("Geometry")
        draft.record.values[check.id] = .checkbox(false)
        draft.record.values[day.id] = .date(year: 2028, month: 2, day: 29)
        draft.record.values[url.id] = .url("example.org")
        draft.record.values[links.id] = .relation([.init(collectionID: item.id, recordID: row.id)])
        for option in tags.choices { draft.select(option.id, in: tags) }
        draft.numbers[count.id] = "invalid"
        XCTAssertThrowsError(try draft.edit())
        draft.numbers[count.id] = "0"
        draft.record.pageText = "First\nSecond"
        XCTAssertEqual(draft.incoming(links.id).map(\.id), [row.id])
        let saved = try await CollectionEditingSession(item).committing(draft.edit(), to: store.collections)
        XCTAssertEqual(saved.item.fields.last?.docsIncomingName, "Incoming")
        let current = try await store.collections.load(id: item.id)
        XCTAssertEqual(current.revision, saved.item.revision)
        XCTAssertEqual(current.records[0].values.count, 8)
        XCTAssertEqual(current.records[0].values[url.id], .url("https://example.org"))
        XCTAssertEqual(current.records[0].values[count.id], .number(0))
        XCTAssertEqual(current.records[0].values[tags.id], .multipleChoice(tags.choices.map(\.id)))
        XCTAssertEqual(current.records[0].pageText, "First\nSecond")
        let copy = DocsRecordDraft.duplicate(current.records[0], in: current)
        XCTAssertNotEqual(copy.id, row.id)
        XCTAssertEqual(copy.values[links.id], .relation([.init(collectionID: item.id, recordID: copy.id)]))
        for view in current.views {
            let sample = try CollectionPreview.sample(current, view: view, docs: true)
            XCTAssertEqual(sample.docs?.shown(in: view.layout, size: .large).first, row.id)
            XCTAssertEqual(sample.rows.first?.first, "Geometry")
        }
        let undo = try await saved.committing(.undo, to: store.collections)
        XCTAssertEqual(undo.item.fields, item.fields)
        XCTAssertEqual(undo.item.records, item.records)
    }

    func testBlockLinkUsesStoredIdentityAndSurvivesRenaming() async throws {
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Repeat\nRepeat")
        let blocks = TextBlockIndex(note.richBodyPlainText).blocks
        note.textBlocks = blocks
        try store.saveDocument(note)
        let matches = DocsRecordBlock.matches(note, query: "Repeat")
        XCTAssertEqual(matches.count, 2)
        let target = try XCTUnwrap(matches.last?.id)
        XCTAssertEqual(TextBlockAddress(url: target.url), target)
        note.richBodyPlainText = "Repeat\nNew title"
        try store.saveDocument(note)
        let resolved = await DocsRecordBlock.resolve(target, store: store)
        XCTAssertEqual(resolved?.title, "New title")
        note.textBlocks = TextBlockIndex(note.richBodyPlainText).blocks
        try store.saveDocument(note)
        let missing = await DocsRecordBlock.resolve(target, store: store)
        XCTAssertNil(missing)
    }

    @MainActor
    func testCoverSurvivesCleanupLibraryEditArchiveAndRestore() async throws {
        let store = VeritasLibraryStore(rootDirectory: root)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 45)).image { renderer in
            UIColor.systemTeal.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 80, height: 45))
        }
        let png = try XCTUnwrap(image.pngData())
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let cover = try DocsCoverImage.prepare(source, store: store)
        XCTAssertLessThanOrEqual(cover.count, CollectionRecord.coverLimit)
        XCTAssertNotNil(UIImage(data: cover))
        var seed = try DocsCollectionPlacement.starter("Gallery", layout: .gallery)
        seed.records[1].docsCoverJPEG = cover
        let item = try await store.collections.create(seed)
        _ = store.cleanUpUnusedAssets()
        var edited = item.records[1]
        edited.pageText = "Saved in Library"
        let changed = try await CollectionEditingSession(item).committing(.changeRecord(edited), to: store.collections)
        let copy = try changed.item.duplicate(named: "Independent")
        XCTAssertEqual(copy.records[1].docsCoverJPEG, cover)
        XCTAssertNotEqual(copy.records[1].id, edited.id)
        var blobs = [String: Data]()
        let manifest = try LibraryCollectionBackup.stage(from: store.collections) { blobs[$0] = $1 }
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("restored"))
        let report = manifest.restore(into: target.collections, policy: .keepLocal) { try XCTUnwrap(blobs[$0]) }
        XCTAssertEqual(report.restored, 1)
        let restored = try await target.collections.load(id: item.id)
        XCTAssertEqual(restored.records, changed.item.records)
        let sample = try CollectionPreview.sample(restored, view: restored.views[0], docs: true)
        XCTAssertEqual(sample.docs?.covers, [edited.id: cover])
        XCTAssertNil(try CollectionPreview.sample(restored, view: restored.views[0], forExport: true, docs: true).docs)
        edited.docsCoverJPEG = nil
        let cleared = try await changed.committing(.changeRecord(edited), to: store.collections)
        XCTAssertEqual(cleared.item.schemaVersion, 3)
        XCTAssertNil(cleared.item.records[1].docsCoverJPEG)
    }
}
