import SwiftUI
import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsInspectorTests: XCTestCase {
    func testTablePatternScanThrowsOnLateFailureInsteadOfReturningAMiss() throws {
        let options = DocsFindOptions(regularExpression: true)
        var scan = DocsFindTableScan()
        let query = "task-[0-9]+"
        XCTAssertEqual(try scan.scan("task-42", query: query, options: options), [NSRange(location: 0, length: 7)])
        XCTAssertThrowsError(try scan.scan(String(repeating: "a", count: DocsSearchPattern.maxInput + 1),
                                           query: query, options: options))
        var retry = DocsFindTableScan()
        XCTAssertTrue(try retry.scan("no task", query: query, options: options).isEmpty)
    }

    func testPatternLimitKeepsSearchableFieldsAndReportsIncompleteSources() {
        let large = String(repeating: "x", count: DocsSearchPattern.maxInput + 1)
        let a = CollectionField(name: "A", kind: .text)
        let b = CollectionField(name: "B", kind: .text)
        let record = CollectionRecord(values: [a.id: .text(large), b.id: .text("task-7")], pageText: large)
        let options = DocsFindOptions(regularExpression: true)
        var limits = 0
        let hit = DocsFindRecords.snippet(record, fields: [a, b], query: "task-7", options: options,
                                          onLimit: { limits += 1 })
        XCTAssertEqual(hit, "task-7")
        XCTAssertEqual(limits, 1)
        var doc = VeritasDocument(title: "task-7", layoutMode: .textDocument, richBodyPlainText: "Code")
        doc.textBlocks = [TextBlock(content: .code(.plain, large))]
        let result = DocsInspectorProjection.findWithLimit(query: "task-7", document: doc, snapshot: nil,
                                                           attachments: [], limit: 20, options: options)
        XCTAssertTrue(result.incompleteSources)
        XCTAssertEqual(result.hits.first?.title, "task-7")
        XCTAssertNil(result.patternProblem)
    }

    func testPatternReplaceAllPreparesOneBodyAndTableCandidateOrNothing() throws {
        let text = "task-1 task-999\n☑ task-2"
        var doc = VeritasDocument(title: "Project", layoutMode: .textDocument, richBodyPlainText: text)
        let snap = makeSnapshot(text: text, blocks: [TextBlock(), TextBlock()], noteID: doc.id)
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 260, height: 90), rows: 1, columns: 2)
        table.cells[0].text = "task-1 task-3456"
        table.cells[1].text = "task-2"
        doc.tables = [table]
        var options = DocsFindOptions()
        options.regularExpression = true
        let query = "task-[0-9]+"
        let matches = try options.checkedRanges(in: text, query: query)
        func replace(_ shown: [NSRange]) throws -> VeritasDocument {
            try DocsPatternChange.prepare(.all(shown), note: doc, snapshot: snap, options: options,
                                          page: nil, query: query, replacement: "$1", anchors: [:]).note
        }
        let updated = try replace(matches)
        XCTAssertEqual(updated.richBodyPlainText, "$1 $1\n☑ $1")
        XCTAssertEqual(updated.tables[0].cells.map(\.text), ["$1 $1", "$1"])
        XCTAssertThrowsError(try replace(Array(matches.dropLast())))
        doc.tables[0].cells[1].isFormula = true
        XCTAssertThrowsError(try replace(matches))
        XCTAssertEqual(doc.richBodyPlainText, text)
        XCTAssertEqual(doc.tables[0].cells[0].text, "task-1 task-3456")
    }

    func testPatternReplacementRechecksRangesAnchorsAndProtectedCells() throws {
        var note = VeritasDocument(title: "Tasks", layoutMode: .textDocument, richBodyPlainText: "😀 task-42\nEnd")
        let snap = makeSnapshot(text: note.richBodyPlainText, blocks: [TextBlock(), TextBlock()], noteID: note.id)
        let anchor = snap.index.starts[1]
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 100),
                                       rows: 1, columns: 1, placement: .anchored, anchorCharIndex: anchor)
        table.cells[0].text = "task-1"
        note.tables = [table]
        var options = DocsFindOptions()
        options.regularExpression = true
        func replace(_ target: DocsPatternChange.Target) throws -> VeritasDocument {
            try DocsPatternChange.prepare(target, note: note, snapshot: snap, options: options, page: nil,
                                          query: "task-[0-9]+", replacement: "ok", anchors: [table.id: anchor]).note
        }
        let changed = try replace(.body(NSRange(location: 3, length: 7)))
        XCTAssertEqual(changed.richBodyPlainText, "😀 ok\nEnd")
        XCTAssertEqual(changed.tables.first?.anchorCharIndex, anchor - 5)
        XCTAssertEqual(changed.textBlocks, snap.index.blocks)
        XCTAssertThrowsError(try replace(.body(NSRange(location: 3, length: 6))))
        let cell = DocsPatternChange.Target.cell(table.id, 0, 0, NSRange(location: 0, length: 6))
        XCTAssertEqual(try replace(cell).tables[0].cells[0].text, "ok")
        note.tables[0].cells[0].isFormula = true
        XCTAssertThrowsError(try replace(cell))
        note.tables[0].cells[0].isFormula = false
        note.tables[0].cells[0].docsPageID = UUID()
        XCTAssertThrowsError(try replace(cell))
        XCTAssertEqual(note.tables[0].cells[0].text, "task-1")
    }

    func testRegularExpressionFindIsExplicitScopedAndPreservesLiteralMode() throws {
        let page = TextBlock(kind: .page)
        let sibling = TextBlock(kind: .page)
        let text = "One\n😀 task-4 TASK-52 task-3x\nTwo\ntask-99"
        let rows = [page, TextBlock(depth: 1), sibling, TextBlock(depth: 1)]
        let index = TextBlockIndex(text, saved: rows)
        let query = "task-[0-9]+"
        var options = DocsFindOptions()
        XCTAssertTrue(options.ranges(in: text, query: query).isEmpty)
        options.regularExpression = true
        options.pageOnly = true
        options.wholeWords = true
        let hits = try options.checkedRanges(in: text, query: query, index: index, page: page.id)
        XCTAssertEqual(hits.map { (text as NSString).substring(with: $0) }, ["task-4", "TASK-52"])
        options.matchCase = true
        XCTAssertEqual(options.ranges(in: text, query: query, index: index, page: page.id), [NSRange(location: 7, length: 6)])
        XCTAssertThrowsError(try options.checkedRanges(in: text, query: "(a+)+"))
        XCTAssertTrue(options.ranges(in: text, query: "(a+)+").isEmpty)
        let doc = VeritasDocument(title: "Project", layoutMode: .textDocument, richBodyPlainText: text)
        let result = DocsInspectorProjection.findWithLimit(query: "(", document: doc, snapshot: nil,
                                                           attachments: [], limit: 1, options: options)
        XCTAssertNotNil(result.patternProblem)
        XCTAssertTrue(result.hits.isEmpty)
    }

    func testBacklinksPreferUnsavedAttributedBodyAndNeverFallbackForMissingOwner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let source = VeritasDocument(title: "Live", layoutMode: .textDocument)
        let target = TextBlockAddress(noteID: UUID(), blockID: UUID())
        let rich = NSAttributedString(string: "New", attributes: [.link: target.url])
        let index = TextBlockIndex(rich.string, saved: [TextBlock()])
        let rows = TextBlockBacklink.rows(owner: source.id, title: source.title, rich: rich,
                                         index: index, to: target.noteID, page: target.blockID)
        let id = try XCTUnwrap(rows.first?.id)
        let cards = [NoteCardSummary(from: source)]
        var live = DocsBacklinkOwners(mounted: [source.id], rows: [source.id: rows])
        let result = await live.scan(store, cards: cards, destination: target.noteID, page: target.blockID)
        XCTAssertEqual(result.0.map(\.id), [id])
        XCTAssertEqual(result.1, 0)
        live.rows[source.id] = []
        let valid = await DocsBacklinkOwners.valid(id, page: target.blockID, store: store, live: { live })
        XCTAssertFalse(valid)
        live.rows[source.id] = nil
        let partial = await live.scan(store, cards: cards, destination: target.noteID, page: target.blockID)
        XCTAssertEqual(partial.1, 1)
    }

    func testFolderPullRespectsAxisReversalAndRightToLeftLayout() {
        var vertical = DocsFolderPull()
        vertical.track(CGSize(width: -4, height: 24), rtl: false, open: false, width: 132)
        vertical.track(CGSize(width: -180, height: 40), rtl: false, open: false, width: 132)
        XCTAssertEqual(vertical.distance, 0)
        for rtl in [false, true] {
            let sign: CGFloat = rtl ? 1 : -1
            var pull = DocsFolderPull()
            pull.track(CGSize(width: sign * 57, height: 3), rtl: rtl, open: false, width: 132)
            XCTAssertEqual(pull.distance, 57)
            pull.track(CGSize(width: sign * 240, height: 3), rtl: rtl, open: false, width: 132)
            XCTAssertEqual(pull.distance, 132)
            pull.track(CGSize(width: -sign * 80, height: 3), rtl: rtl, open: true, width: 132)
            XCTAssertEqual(pull.distance, 52)
        }
    }

    func testSidebarExportRechecksSameSecondBodyChangesBeforeDelivery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var doc = VeritasDocument(title: "Same", layoutMode: .textDocument, richBodyPlainText: "Original")
        let card = NoteCardSummary(from: doc)
        try store.saveDocument(doc)
        try store.saveManifest(.init(summaries: [card]))
        XCTAssertThrowsError(try DocsExportSource.folder(card, mounted: [doc.id], store: store))
        let source = try DocsExportSource.folder(card, mounted: [], store: store)
        XCTAssertEqual(source.folderCard?.id, doc.id)
        XCTAssertEqual(source.document.richBodyPlainText, "Original")
        try source.validateFolderDelivery(mounted: [], store: store)
        XCTAssertThrowsError(try source.validateFolderDelivery(mounted: [doc.id], store: store))
        doc.richBodyPlainText = "Changed"
        try store.saveDocument(doc)
        XCTAssertThrowsError(try source.validateFolderDelivery(mounted: [], store: store))
    }

    func testFolderActionsRejectMountedAndChangedDocsBeforeAtomicMetadataUpdate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let doc = VeritasDocument(title: "Same", layoutMode: .textDocument, richBodyPlainText: "Original")
        let ink = VeritasDocument(title: "Same", layoutMode: .whiteboard)
        let card = NoteCardSummary(from: doc), peer = NoteCardSummary(from: ink)
        try store.saveDocument(doc)
        try store.saveDocument(ink)
        try store.saveManifest(.init(summaries: [card, peer]))
        XCTAssertThrowsError(try DocsFolderChange.trash.publish(peer, mounted: [], store: store))
        XCTAssertThrowsError(try DocsFolderChange.trash.publish(card, mounted: [doc.id], store: store))
        let star = try DocsFolderChange.favorite(true).publish(card, mounted: [ink.id], store: store)
        XCTAssertTrue(try store.loadDocument(id: doc.id).isFavorite)
        XCTAssertThrowsError(try DocsFolderChange.trash.publish(card, mounted: [], store: store))
        let removed = try DocsFolderChange.trash.publish(star, mounted: [], store: store)
        let reopened = try store.loadDocument(id: doc.id)
        XCTAssertNotNil(removed.deletedAt)
        XCTAssertEqual(reopened.deletedAt, removed.deletedAt)
        XCTAssertEqual(reopened.richBodyPlainText, "Original")
        XCTAssertNil(try store.loadDocument(id: ink.id).deletedAt)
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [doc.id]))
    }

    func testRecordSnippetFindsFullBodyAndRespectsPropertyOrder() throws {
        let a = CollectionField(name: "Details", kind: .text)
        let b = CollectionField(name: "Link", kind: .url)
        var record = CollectionRecord(values: [b.id: .url("https://example.org/resume"),
                                               a.id: .text("Résumé text")],
                                      pageText: String(repeating: "🌱", count: 110) + "résumé body")
        func match(_ fields: [CollectionField], options: DocsFindOptions = .init()) -> String? {
            DocsFindRecords.snippet(record, fields: fields, query: "resume", options: options)
        }
        XCTAssertTrue(try XCTUnwrap(match([a, b])).contains("résumé body"))
        record.pageText = nil
        XCTAssertEqual(match([a, b]), "Résumé text")
        XCTAssertTrue(try XCTUnwrap(match([b, a])).contains("example.org/resume"))
        XCTAssertTrue(try XCTUnwrap(match([a, b], options: .init(matchAccents: true))).contains("example.org/resume"))
    }

    func testFindPlacementCannotJumpToAnOldBlockAtTheSameOffset() throws {
        let first = TextBlock(), second = TextBlock()
        var doc = VeritasDocument(title: "Same", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        let link = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: CollectionPlacement(.text(2)))
        try doc.setCollectionReferences([link])
        let original = makeSnapshot(text: "A\nB", blocks: [first, second], noteID: doc.id)
        let reordered = makeSnapshot(text: "B\nA", blocks: [second, first], noteID: doc.id)
        func accepts(_ snapshot: TextBlockSnapshot) -> Bool {
            DocsFindRecords.accepts(link, at: second.id, in: doc, snapshot: snapshot, options: .init(), page: nil)
        }
        XCTAssertTrue(accepts(original))
        XCTAssertFalse(accepts(reordered))
        XCTAssertFalse(accepts(makeSnapshot(text: "A\nB", blocks: [first, second])))
        XCTAssertFalse(accepts(makeSnapshot(text: "A", blocks: [second], noteID: doc.id)))
        XCTAssertFalse(DocsFindRecords.accepts(link, at: second.id, in: doc, snapshot: original,
                                             options: .init(pageOnly: true), page: UUID()))
    }

    func testFindRecordPlacementRequiresLiveMatchingViewAndOwner() throws {
        let owner = VeritasCollection(name: "Shared")
        let link = CollectionReference(collectionID: owner.id, viewID: try XCTUnwrap(owner.views.first?.id))
        let placement = DocsFindRecords.Placement(link: link, block: UUID(), path: "Shared")
        XCTAssertTrue(placement.accepts(owner))
        XCTAssertFalse(placement.accepts(VeritasCollection(name: owner.name, views: owner.views)))
        var changed = owner
        changed.views = [CollectionSavedView()]
        XCTAssertFalse(placement.accepts(changed))
        let data = try JSONEncoder().encode(owner)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["deletedAt"] = object["modifiedAt"]
        let trashed = try JSONDecoder().decode(VeritasCollection.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(placement.accepts(trashed))
    }

    func testAudioAttachmentDurationSurvivesMalformedMetadata() {
        var doc = VeritasDocument(title: "Durations", layoutMode: .textDocument)
        let times: [Double] = [95.5, 0, -0.5, .nan, .infinity, .greatestFiniteMagnitude]
        doc.audioTracks = times.map { VeritasAudioTrack(filename: "audio.m4a", durationSeconds: $0) }
        let rows = DocsInspectorProjection.attachments(document: doc, snapshot: nil).filter { $0.kind == .audio }
        XCTAssertEqual(rows.map(\.objectID), doc.audioTracks.map { Optional($0.id) })
        XCTAssertEqual(rows.map(\.subtitle), ["1:35", "0:00"] + Array(repeating: "Duration unavailable", count: 4))
    }

    func testFindLabelsHighlightComposedMatchesWithoutChangingText() {
        let source = "🌱 Cafe\u{301} Cafeteria CAFE"
        var options = DocsFindOptions()
        options.wholeWords = true
        let spans = options.ranges(in: source, query: "cafe")
        XCTAssertEqual(spans, [NSRange(location: 3, length: 5), NSRange(location: 19, length: 4)])
        XCTAssertEqual(options.ranges(in: "Cafe\u{301}x", query: "cafe"), [])
        var strictAccents = options
        strictAccents.matchAccents = true
        XCTAssertEqual(strictAccents.ranges(in: source, query: "cafe"), [NSRange(location: 19, length: 4)])
        XCTAssertTrue(options.ranges(in: "👩‍🚀", query: "👩").isEmpty)
        let label = DocsInspectorProjection.highlighted(source, query: "cafe", options: options, tint: .blue)
        XCTAssertEqual(String(label.characters), source)
        XCTAssertEqual(label.runs.filter { $0.backgroundColor != nil }.count, 2)
        options.matchCase = true
        let strict = DocsInspectorProjection.highlighted(source, query: "cafe", options: options, tint: .blue)
        XCTAssertFalse(strict.runs.contains { $0.backgroundColor != nil })
    }

    func testInspectorLinkIdentitySurvivesBlockMoveAndRejectsRetargeting() throws {
        let doc = VeritasDocument(layoutMode: .textDocument)
        let target = TextBlock(), other = TextBlock()
        func snapshot(_ prefix: String, url: String) -> TextBlockSnapshot {
            let rich = NSMutableAttributedString(string: prefix + "same same")
            for offset in [0, 5] {
                rich.addAttribute(.link, value: url, range: NSRange(location: prefix.utf16.count + offset, length: 4))
            }
            return TextBlockSnapshot(noteID: doc.id, index: TextBlockIndex(rich.string, saved: [other, target]),
                                     rich: rich, caret: 0)
        }
        let first = snapshot("A\n", url: "https://example.org")
        let rows = DocsInspectorProjection.attachments(document: doc, snapshot: first)
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
        let second = try XCTUnwrap(rows.last)
        let moved = snapshot("A long title 🌱\n", url: "https://example.org")
        XCTAssertEqual(DocsInspectorProjection.currentAttachment(second, document: doc, snapshot: moved), second)
        let changed = snapshot("A\n", url: "https://example.com")
        XCTAssertNil(DocsInspectorProjection.currentAttachment(second, document: doc, snapshot: changed))
    }

    func testFindSourceRefusesRevisedOrRetargetedBoardAndChangedEquation() throws {
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Board\nEquation")
        let board = DocsPrivateBoard(title: "Board", payloadFilename: "one.json", searchableText: "needle")
        doc.docsPrivateBoards = [board]
        var block = TextBlock(), equation = TextBlock()
        block.content = .whiteboard(board.id)
        equation.content = .equation("needle + 1")
        let original = makeSnapshot(text: doc.richBodyPlainText, blocks: [block, equation], noteID: doc.id)
        func accepts(_ id: UUID) -> Bool {
            let current = makeSnapshot(text: doc.richBodyPlainText, blocks: [block, equation], noteID: doc.id)
            return DocsFindOptions().acceptsSource(id, from: original, boards: [board], current: current,
                                                   document: doc, query: "needle", page: nil)
        }
        XCTAssertTrue(accepts(block.id))
        XCTAssertTrue(accepts(equation.id))
        doc.docsPrivateBoards?[0].revision += 1
        XCTAssertFalse(accepts(block.id))
        doc.docsPrivateBoards = [board]
        block.content = .whiteboard(UUID())
        XCTAssertFalse(accepts(block.id))
        equation.content = .equation("needle + 2")
        XCTAssertFalse(accepts(equation.id))
    }

    func testOutlineFollowsSurvivingIdentityAndRejectsOldOffsets() throws {
        let section = TextBlock(kind: .section)
        let other = TextBlock(kind: .section)
        let snapshot = makeSnapshot(text: "Same\nRenamed", blocks: [other, section])
        XCTAssertEqual(DocsInspectorProjection.outlineTarget(section.id, in: snapshot)?.id, section.id)
        let removed = makeSnapshot(text: "Same", blocks: [other])
        XCTAssertNil(DocsInspectorProjection.outlineTarget(section.id, in: removed))
        let paragraph = TextBlock()
        let plain = makeSnapshot(text: "Same", blocks: [paragraph])
        XCTAssertNil(DocsInspectorProjection.outlineTarget(paragraph.id, in: plain))
    }

    func testFindRebasesTheSecondOccurrenceAndRejectsStaleOrOutOfPageHits() throws {
        let note = UUID(), page = TextBlock(kind: .page)
        let target = TextBlock(depth: 1), extra = TextBlock(depth: 1)
        let line = "#orchid and #orchid"
        let old = makeSnapshot(text: "Page\n" + line, blocks: [page, target], noteID: note)
        let shifted = makeSnapshot(text: "Page\n🌱\n" + line, blocks: [page, extra, target], noteID: note)
        var options = DocsFindOptions()
        options.pageOnly = true
        let range = (old.rich.string as NSString).range(of: "#orchid", options: .backwards)
        func result(_ current: TextBlockSnapshot, query: String = "#orchid") -> NSRange? {
            options.relocated(range, block: target.id, from: old, to: current, query: query, page: page.id)
        }
        XCTAssertEqual(result(shifted), (shifted.rich.string as NSString).range(of: "#orchid", options: .backwards))
        XCTAssertNil(result(shifted, query: "Page"))
        let edited = makeSnapshot(text: "Page\n#orchid and #orchid!", blocks: [page, target], noteID: note)
        XCTAssertNil(result(edited))
        let sibling = TextBlock(kind: .page)
        XCTAssertNil(result(makeSnapshot(text: "Page\nOther\n" + line, blocks: [page, sibling, target], noteID: note)))
        XCTAssertNil(result(makeSnapshot(text: "Page\n" + line, blocks: [page, extra], noteID: note)))
        XCTAssertNil(result(makeSnapshot(text: "Page\n" + line, blocks: [page, target])))
    }

    private func makeSnapshot(text: String, blocks: [TextBlock], noteID: UUID = UUID()) -> TextBlockSnapshot {
        let rich = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 15.5)
        ])
        let index = TextBlockIndex(rich.string, saved: blocks)
        return TextBlockSnapshot(noteID: noteID, index: index, rich: rich, caret: 0)
    }

    func testTaskProjectionExcludesEmptyLinesAndPreservesAncestors() {
        let page = TextBlock(kind: .page, depth: 0)
        let activeTask = TextBlock(kind: .paragraph, depth: 1)
        let doneTask = TextBlock(kind: .paragraph, depth: 1)
        let blankTask = TextBlock(kind: .paragraph, depth: 1)
        let plain = "Project Plan\n☐ Write specs\n☑ Review diff\n☐   "
        let doc = VeritasDocument(title: "Plan", layoutMode: .textDocument, richBodyPlainText: plain)
        let snap = makeSnapshot(text: plain, blocks: [page, activeTask, doneTask, blankTask], noteID: doc.id)

        let tasks = DocsInspectorProjection.tasks(document: doc, snapshot: snap)
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(tasks[0].title, "Write specs")
        XCTAssertFalse(tasks[0].isCompleted)
        XCTAssertEqual(tasks[0].ancestorLabel, "Project Plan")
        XCTAssertEqual(tasks[1].title, "Review diff")
        XCTAssertTrue(tasks[1].isCompleted)
    }

    func testAttachmentsAndFindCoverTextTablesCollectionsAndAudio() {
        var doc = VeritasDocument(title: "Spec", layoutMode: .textDocument, richBodyPlainText: "Alpha beta\nFormula x+y")
        let img = VeritasImageObject(assetFilename: "diagram-alpha.png", rect: RectD(x: 0, y: 0, width: 100, height: 80),
                                     pageIndex: 0, zOrder: 1, placement: .anchored, anchorCharIndex: 0)
        let tbl = VeritasTableObject(rect: RectD(x: 0, y: 100, width: 300, height: 120), rows: 3, columns: 4)
        let track = VeritasAudioTrack(filename: "memo.m4a", durationSeconds: 95)
        doc.images = [img]
        doc.tables = [tbl]
        doc.audioTracks = [track]
        let snap = makeSnapshot(text: doc.richBodyPlainText,
                                blocks: [TextBlock(kind: .paragraph, depth: 0),
                                         TextBlock(kind: .paragraph, depth: 0)],
                                noteID: doc.id)

        let atts = DocsInspectorProjection.attachments(document: doc, snapshot: snap)
        XCTAssertEqual(atts.filter { $0.kind == .image }.count, 1)
        XCTAssertEqual(atts.filter { $0.kind == .table }.first?.subtitle, "3×4")
        XCTAssertEqual(atts.filter { $0.kind == .audio }.first?.subtitle, "1:35")

        let hits = DocsInspectorProjection.find(query: "alpha", document: doc, snapshot: snap, attachments: atts)
        XCTAssertEqual(hits.count, 2) // text line + diagram-alpha.png attachment
    }

    func testStatsComputeExactCountsAndReadingTime() {
        let doc = VeritasDocument(title: "Memo", layoutMode: .textDocument,
                                  richBodyPlainText: "One two three four\n☐ Ship build\n☑ Verify SHA")
        let blocks = [TextBlock(kind: .paragraph, depth: 0),
                      TextBlock(kind: .paragraph, depth: 0),
                      TextBlock(kind: .paragraph, depth: 0)]
        let snap = makeSnapshot(text: doc.richBodyPlainText, blocks: blocks, noteID: doc.id)
        let tasks = DocsInspectorProjection.tasks(document: doc, snapshot: snap)
        let atts = DocsInspectorProjection.attachments(document: doc, snapshot: snap)
        let stats = DocsInspectorProjection.stats(document: doc, snapshot: snap, tasks: tasks, attachments: atts)

        XCTAssertGreaterThanOrEqual(stats.words, 8)
        XCTAssertEqual(stats.blocks, 3)
        XCTAssertEqual(stats.tasksTotal, 2)
        XCTAssertEqual(stats.tasksCompleted, 1)
        XCTAssertEqual(stats.readingMinutes, 1)
    }

    func testB04MentionQueryRequiresTypedBoundaryAndKeepsDuplicateTitlesDistinct() throws {
        XCTAssertNil(DocsMentionQuery.trigger(text: "user", caret: 4, typed: "@"))
        XCTAssertNil(DocsMentionQuery.trigger(text: "\\", caret: 1, typed: "@"))
        XCTAssertNil(DocsMentionQuery.trigger(text: "", caret: 0, typed: "["))
        XCTAssertEqual(DocsMentionQuery.trigger(text: "😀 [", caret: 4, typed: "["), 3)
        XCTAssertEqual(DocsMentionQuery.trigger(text: "", caret: 0, typed: "@"), 0)
        let text = "Parent\nSame\nSame\n@"
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        var menu = try XCTUnwrap(DocsMentionQuery(owner: UUID(), revision: 2, route: DocsPageRoute(),
                                                  index: index, text: text as NSString, start: index.starts[3],
                                                  caret: index.length, recent: [blocks[2].id]))
        let filtered = text + "sam"
        let current = TextBlockIndex(filtered, saved: blocks)
        XCTAssertTrue(menu.update(text: filtered as NSString, index: current,
                                  selection: NSRange(location: current.length, length: 0), edit: 3))
        XCTAssertEqual(menu.matches.map(\.id), [blocks[2].id, blocks[1].id])
        XCTAssertEqual(menu.matches.last?.path, "Parent")
        XCTAssertFalse(menu.update(text: filtered as NSString, index: TextBlockIndex(filtered),
                                   selection: NSRange(location: current.length, length: 0), edit: 4))
    }

    func testB04RejectedMentionDoesNotPolluteRecents() {
        let cache = DocsRecentMentionCache.shared
        let owner = UUID()
        let valid = TextBlockAddress(noteID: owner, blockID: UUID())
        let rejected = TextBlockAddress(noteID: owner, blockID: UUID())
        cache.commit(valid) { XCTAssertTrue(cache.recentIDs(for: owner).isEmpty) }
        XCTAssertThrowsError(try cache.commit(rejected) { throw TextBlockError.stale })
        XCTAssertEqual(cache.recentIDs(for: owner), [valid.blockID])
    }

    func testRecentMentionCacheDeduplicatesAndCapsAtSix() {
        let noteID = UUID()
        let ids = (0..<8).map { _ in UUID() }
        for id in ids {
            DocsRecentMentionCache.shared.record(noteID: noteID, blockID: id)
        }
        DocsRecentMentionCache.shared.record(noteID: noteID, blockID: ids[4])
        let recent = DocsRecentMentionCache.shared.recentIDs(for: noteID)
        XCTAssertEqual(recent.count, 6)
        XCTAssertEqual(recent.first, ids[4])
        XCTAssertEqual(Set(recent).count, 6)
    }
}
