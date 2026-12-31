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
        // Test mismatched storage length separately from changes to the target block.
        let longerTail = "\u{FFFC}\nChanged"
        XCTAssertNil(occurrence.resolve(doc.id, index: index, text: longerTail as NSString))
        let refreshedIndex = TextBlockIndex(longerTail, saved: doc.textBlocks)
        XCTAssertEqual(occurrence.resolve(doc.id, index: refreshedIndex, text: longerTail as NSString),
                       NSRange(location: 0, length: 1))
        let changed = "Changed\nTail"
        let changedIndex = TextBlockIndex(changed, saved: doc.textBlocks)
        XCTAssertNil(occurrence.resolve(doc.id, index: changedIndex, text: changed as NSString))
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
