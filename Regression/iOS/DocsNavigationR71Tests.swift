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
}
