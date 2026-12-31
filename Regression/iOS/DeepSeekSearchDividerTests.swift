import XCTest
import DocumentModel
@testable import Veritas

final class DeepSeekSearchDividerTests: XCTestCase {
    func testDividerBlockHitResolvesToLiveAttachmentRange() throws {
        var doc = VeritasDocument(title: "Divider", layoutMode: .textDocument,
                                  richBodyPlainText: "---\nTail")
        doc.textBlocks = [TextBlock(), TextBlock()]
        let hit = try XCTUnwrap(DocsContentSearch.match(doc, query: DocsSearchQuery("\"-\"")))
        XCTAssertEqual(hit.block, doc.textBlocks?[0].id)
        let occurrence = try DocsContentSearch.Occurrence(hit: hit, note: doc)
        let live = "\u{FFFC}\nTail"
        let index = TextBlockIndex(live, saved: doc.textBlocks)
        XCTAssertEqual(occurrence.resolve(doc.id, index: index, text: live as NSString),
                       NSRange(location: 0, length: 1))
        XCTAssertNil(occurrence.resolve(UUID(), index: index, text: live as NSString))
        XCTAssertNil(occurrence.resolve(doc.id, index: index, text: "\u{FFFC}\nChanged" as NSString))
    }

    func testLiveAndSavedDividerOffsetsWithSurrogatePairAndStaleText() throws {
        for prefix in ["", "🌊 "] {
            let live = prefix + "\u{FFFC} Tail"
            for text in [live, prefix + "--- Tail"] {
                var doc = VeritasDocument(title: "Divider", layoutMode: .textDocument, richBodyPlainText: text)
                doc.textBlocks = [TextBlock()]
                let hit = try XCTUnwrap(DocsContentSearch.match(doc, query: DocsSearchQuery("Tail")))
                let occurrence = try DocsContentSearch.Occurrence(hit: hit, note: doc)
                let index = TextBlockIndex(live, saved: doc.textBlocks)
                XCTAssertEqual(occurrence.resolve(doc.id, index: index, text: live as NSString),
                               NSRange(location: prefix.utf16.count + 2, length: 4))
                let changed = live.replacingOccurrences(of: "Tail", with: "Fail")
                XCTAssertNil(occurrence.resolve(doc.id, index: index, text: changed as NSString))
            }
        }
    }
}
