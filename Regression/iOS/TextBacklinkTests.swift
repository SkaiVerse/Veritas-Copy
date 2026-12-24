import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextBacklinkTests: XCTestCase {
    @MainActor
    func testStyledLinksResolveOnlyTheirSourceParagraphs() throws {
        let destination = TextBlockAddress(noteID: UUID(), blockID: UUID())
        var source = VeritasDocument(title: "Source", layoutMode: .textDocument)
        let body = NSMutableAttributedString(string: "First link here\nSecond\nOther")
        body.addAttribute(.link, value: destination.url, range: NSRange(location: 0, length: 5))
        body.addAttribute(.link, value: destination.url, range: NSRange(location: 6, length: 4))
        body.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 18), range: NSRange(location: 0, length: 2))
        body.addAttribute(.link, value: destination.url, range: NSRange(location: 16, length: 6))
        body.addAttribute(.link, value: try XCTUnwrap(URL(string: "https://example.org")),
                          range: NSRange(location: 23, length: 5))
        source.textBlocks = [TextBlock(), TextBlock(), TextBlock()]
        source = try TextBlockRTF.saving(body, into: source)
        let rows = try TextBlockBacklink.rows(in: source, to: destination.noteID)
        XCTAssertEqual(rows.map(\.excerpt), ["First link here", "Second"])
        XCTAssertEqual(rows.map(\.id.source.blockID), Array(try XCTUnwrap(source.textBlocks).prefix(2)).map(\.id))
        XCTAssertTrue(rows.allSatisfy { $0.id.target == destination })
        XCTAssertTrue(try TextBlockBacklink.rows(in: source, to: UUID()).isEmpty)
        body.removeAttribute(.link, range: NSRange(location: 0, length: body.length))
        let updated = try TextBlockRTF.saving(body, into: source)
        XCTAssertTrue(try TextBlockBacklink.rows(in: updated, to: destination.noteID).isEmpty)
        source.deletedAt = Date()
        XCTAssertTrue(try TextBlockBacklink.rows(in: source, to: destination.noteID).isEmpty)
    }

    func testReadFailuresDoNotDiscardValidResults() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let good = VeritasDocument(layoutMode: .textDocument)
        let bad = VeritasDocument(layoutMode: .textDocument)
        try store.saveDocument(good)
        try store.saveDocument(bad)
        let summaries = [good, bad].map { NoteCardSummary(from: $0) }
        let (ids, failed) = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [UUID] in
            if doc.id == bad.id { throw TextBlockError.stale }
            return [doc.id]
        }
        XCTAssertEqual(ids, [good.id])
        XCTAssertEqual(failed, 1)
    }
}
