import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsNavigationR71Tests: XCTestCase {
    func testR71RailDockBoundaryAt779And780And781() {
        let narrow = DocsRailLayout(paneWidth: 779)
        let exact = DocsRailLayout(paneWidth: 780)
        let wide = DocsRailLayout(paneWidth: 781)
        XCTAssertFalse(narrow.docked)
        XCTAssertEqual(narrow.inset, 0)
        XCTAssertTrue(exact.docked)
        XCTAssertEqual(exact.inset, 276)
        XCTAssertTrue(wide.docked)
        XCTAssertEqual(wide.inset, 276)
    }

    func testR71ReconcileResetsStaleFindMatchWhenQueryIsBlank() {
        let body = "One\nTwo"
        let blocks = [TextBlock(), TextBlock()]
        let index = TextBlockIndex(body, saved: blocks)
        var state = DocsNavigationState()
        state.find = .init(query: "   ", replacement: "", match: 7)
        _ = state.reconcile(with: index)
        XCTAssertEqual(state.find.match, 0)

        state.find = .init(query: "Two", replacement: "", match: 3)
        _ = state.reconcile(with: index)
        XCTAssertEqual(state.find.match, 3)
    }

    @MainActor
    func testR71DuplicateTitleStaleNavigationAndSameNameTagIsolation() async throws {
        let childA = TextBlock(kind: .page)
        let childB = TextBlock(kind: .page)
        let bodyA = "Shared\nBody with #Launch and #launch"
        let bodyB = "Shared\nSECRET-B #Launch"
        var docA = VeritasDocument(title: "Shared", layoutMode: .textDocument, richBodyPlainText: bodyA)
        docA.textBlocks = [childA, TextBlock(depth: 1)]
        var docB = VeritasDocument(title: "Shared", layoutMode: .textDocument, richBodyPlainText: bodyB)
        docB.textBlocks = [childB, TextBlock(depth: 1)]
        let inkNote = VeritasDocument(title: "Ink #Launch", layoutMode: .whiteboard, richBodyPlainText: "#Launch")

        // Quick index distinguishes duplicate titles and never leaks handwritten notes.
        var qIndex = DocsQuickIndex()
        qIndex.add(docA, folder: "Work")
        qIndex.add(docB, folder: "Work")
        qIndex.add(inkNote, folder: "Work")
        let distinguished = DocsQuickIndex.distinguish(qIndex.rows)
        let tagRows = distinguished.filter { if case .tag = $0.target { return true }; return false }
        XCTAssertEqual(tagRows.count, 3)
        XCTAssertFalse(tagRows.contains { $0.root == inkNote.id })
        XCTAssertEqual(Set(tagRows.compactMap(\.root)), Set([docA.id, docB.id]))

        // Stale navigation transaction targeting duplicate-title B cannot overwrite live A.
        var published = false
        let currentDoc = docA
        do {
            try DocsNavigationTransaction.run(
                .block(.primary, TextBlockAddress(noteID: docB.id, blockID: childB.id)),
                primary: docA.id, secondary: nil,
                current: { $0 == .primary ? currentDoc : nil },
                load: { _ in docB },
                valid: { false }, // simulates stale owner after pane change
                flush: { _, _ in true },
                save: { _ in XCTFail("Stale navigation must not save") },
                publish: { _ in published = true }
            )
            XCTFail("Expected stale navigation error")
        } catch DocsNavigationError.changed {
            XCTAssertFalse(published)
        }
    }

    @MainActor
    func testR71EmptyDocAndAncestorTitlesFormatCleanlyInRecordsAndBacklinks() throws {
        // DocsFindRecords empty document title and empty ancestor page title fallbacks.
        let body = "\nChild"
        let rootPage = TextBlock(kind: .page)
        let child = TextBlock(depth: 1)
        var doc = VeritasDocument(title: "", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = [rootPage, child]
        let ref = CollectionReference(collectionID: UUID(), viewID: UUID(),
                                      placement: CollectionPlacement(.text(1)))
        try doc.setCollectionReferences([ref])
        let index = TextBlockIndex(body, saved: doc.textBlocks)
        let snapshot = TextBlockSnapshot(noteID: doc.id, index: index,
                                         rich: NSAttributedString(string: body), caret: 0)
        let placements = DocsFindRecords.placements(doc, snapshot: snapshot, options: DocsFindOptions(), page: nil)
        XCTAssertEqual(placements.count, 1)
        XCTAssertTrue(placements[0].path.hasPrefix("Document"))
        XCTAssertTrue(placements[0].path.contains("Untitled (#1)"))

        // TextBlockBacklink guards zero-length links and falls back to Untitled for empty note title.
        let targetNote = UUID()
        let targetBlock = UUID()
        let linkURL = TextBlockAddress(noteID: targetNote, blockID: targetBlock).url
        let rich = NSMutableAttributedString(string: "See target")
        rich.addAttribute(.link, value: linkURL, range: NSRange(location: 4, length: 6))
        var sourceDoc = VeritasDocument(title: "", layoutMode: .textDocument, richBodyPlainText: "See target")
        sourceDoc.textBlocks = [TextBlock()]
        sourceDoc.richBodyRTFData = try rich.data(from: NSRange(location: 0, length: rich.length),
                                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let backlinks = try TextBlockBacklink.rows(in: sourceDoc, to: targetNote, page: targetBlock)
        XCTAssertEqual(backlinks.count, 1)
        XCTAssertEqual(backlinks[0].title, "Untitled")
    }

    func testR71InlineTagExclusionsAndUnicodeOrdering() {
        let text = "Keep #Café #apple #Zebra https://example.com/#frag `#code` $#math$ [x](#anchor)\n```\n#fenced\n```"
        let index = TextBlockIndex(text)
        let tokens = DocsInlineTags.scan(text, index: index)
        XCTAssertEqual(tokens.map(\.name), ["Café", "apple", "Zebra"])
        let sorted = tokens.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        XCTAssertEqual(sorted.first, "apple")
        XCTAssertEqual(sorted.last, "Zebra")
    }

    @MainActor
    func testPhase4HeadingIdentitySurvivesRenameAndReorder() throws {
        let hMiddle = TextBlock(kind: .section, depth: 0)
        let one = TextBlock(kind: .page, depth: 0)
        let deep = TextBlock(kind: .page, depth: 1)
        let two = TextBlock(kind: .page, depth: 0)
        let body = "\nOne\nDeep\nTwo"
        var note = VeritasDocument(title: "Outline", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [hMiddle, one, deep, two]
        let index = TextBlockIndex(body, saved: note.textBlocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index,
                                         rich: NSAttributedString(string: body), caret: 0)
        let initial = DocsInspectorProjection.outline(snapshot: snapshot, headings: [], cellPages: [])
        XCTAssertEqual(initial.map(\.id), [hMiddle.id, one.id, deep.id, two.id])
        XCTAssertEqual(initial[0].title, "Empty Toggle")

        // Rename Middle and move Two ahead of One while keeping Deep under One.
        let plan = try TextBlockPlan(index, first: two.id, action: .move(.before(one.id)))
        let renamedBody = "Middle 2\nTwo\nOne\nDeep"
        let nextIndex = TextBlockIndex(renamedBody, saved: plan.parts.map(\.block))
        let nextSnapshot = TextBlockSnapshot(noteID: note.id, index: nextIndex,
                                             rich: NSAttributedString(string: renamedBody), caret: 0)
        let updated = DocsInspectorProjection.outline(snapshot: nextSnapshot, headings: [], cellPages: [])
        XCTAssertEqual(updated.map(\.id), [hMiddle.id, two.id, one.id, deep.id])
        XCTAssertEqual(updated[0].title, "Middle 2")
        XCTAssertEqual(updated[3].ancestorPath, ["One"])
    }

    func testPhase4PinnedJumpResolvesAfterReflowAndRejectsStaleOwner() throws {
        let start = TextBlock()
        let end = TextBlock()
        let body = "Start123\nEnd123 and End123"
        let index = TextBlockIndex(body, saved: [start, end])
        let noteID = UUID()
        let route = DocsPageRoute()
        let pin = DocsPinnedJump(block: end.id, offset: 11, length: 6, screenY: 180,
                                 owner: noteID, revision: 4, route: route)
        XCTAssertTrue(pin.matches(owner: noteID, revision: 4, route: route))
        XCTAssertFalse(pin.matches(owner: UUID(), revision: 4, route: route))
        XCTAssertFalse(pin.matches(owner: noteID, revision: 5, route: route))
        var otherRoute = route
        otherRoute.path.append(UUID())
        XCTAssertFalse(pin.matches(owner: noteID, revision: 4, route: otherRoute))

        let resolved = try XCTUnwrap(pin.resolve(in: index))
        XCTAssertEqual((body as NSString).substring(with: resolved), "End123")
        XCTAssertEqual(resolved.location, index.starts[1] + 11)

        // Simulate image growth above pushing End123 down by +240 pt on reflow.
        let viewport = CGRect(x: 0, y: 0, width: 768, height: 600)
        let keyboard = CGRect(x: 0, y: 600, width: 768, height: 240)
        let drifted = CGRect(x: 0, y: 420, width: 120, height: 22)
        XCTAssertEqual(pin.delta(targetRect: drifted, viewport: viewport, keyboard: keyboard), 240)
    }

    @MainActor
    func testPhase4FindSeparatesDuplicateOccurrencesWithContextSnippets() throws {
        let first = TextBlock()
        let page = TextBlock(kind: .page)
        let nested = TextBlock(depth: 1)
        let body = "Alpha context before first #orchid and plenty of distinct middle words separating the second #orchid trailing note\nChild\nDeep #orchid note"
        var note = VeritasDocument(title: "Botany", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [first, page, nested]
        let index = TextBlockIndex(body, saved: note.textBlocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index,
                                         rich: NSAttributedString(string: body), caret: 0)
        let whole = DocsInspectorProjection.findWithLimit(
            query: "#orchid", document: note, snapshot: snapshot,
            attachments: [], limit: 50, options: DocsFindOptions(pageOnly: false), page: nil
        )
        XCTAssertEqual(whole.hits.count, 3)
        XCTAssertEqual(Set(whole.hits.map(\.id)).count, 3)
        XCTAssertEqual(whole.hits[0].occurrenceLabel, "Match 1 of 2")
        XCTAssertEqual(whole.hits[1].occurrenceLabel, "Match 2 of 2")
        XCTAssertNil(whole.hits[2].occurrenceLabel)
        XCTAssertNotEqual(whole.hits[0].snippet, whole.hits[1].snippet)
        XCTAssertTrue(whole.hits[2].ancestorLabel.contains("Child"))

        let scoped = DocsInspectorProjection.findWithLimit(
            query: "#orchid", document: note, snapshot: snapshot,
            attachments: [], limit: 50, options: DocsFindOptions(pageOnly: true), page: page.id
        )
        XCTAssertEqual(scoped.hits.count, 1)
        XCTAssertEqual(scoped.hits[0].blockID, nested.id)
    }
}
