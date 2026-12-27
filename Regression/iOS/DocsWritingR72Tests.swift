import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsWritingR72Tests: XCTestCase {
    func testR72ContrastClampsExtendedSRGBWithoutNaN() {
        let extended = UIColor(displayP3Red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let white = UIColor.white
        let ratio = DocsFormat.contrast(extended, white)
        XCTAssertTrue(ratio.isFinite)
        XCTAssertGreaterThanOrEqual(ratio, 1.0)
        XCTAssertLessThanOrEqual(ratio, 21.0)

        let bw = DocsFormat.contrast(.black, .white)
        XCTAssertEqual(bw, 21.0, accuracy: 0.05)
    }

    func testR72InsertionRejectsStaleSlashWithSuffixOrChangedEdit() throws {
        let text = "/coll suffix"
        let doc = VeritasDocument(title: "Slash", layoutMode: .textDocument, richBodyPlainText: text)
        let index = TextBlockIndex(text)
        let rich = NSAttributedString(string: text)
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: rich, caret: 5)
        let slash = try XCTUnwrap(TextDocSlashState.detect(text as NSString, selection: NSRange(location: 5, length: 0)))
        XCTAssertEqual(slash.query, "coll")

        let insertion = DocsInsertion(
            source: snap,
            selection: NSRange(location: 5, length: 0),
            slash: slash,
            revision: 1,
            y: 0,
            anchors: [:],
            originalBody: (doc.richBodyPlainText, doc.richBodyRTFData)
        )
        // Cancelling / preparing leaves suffix untouched after consuming exact "/coll" range.
        let (_, prepared) = try insertion.prepared(doc)
        XCTAssertEqual(prepared.rich.string, " suffix")

        // Stale revision or altered selection must fail closed without mutating the body.
        XCTAssertThrowsError(try insertion.check(live: snap, selection: NSRange(location: 4, length: 0),
                                                 revision: 1, anchors: [:], reading: false))
        XCTAssertThrowsError(try insertion.check(live: snap, selection: NSRange(location: 5, length: 0),
                                                 revision: 2, anchors: [:], reading: false))
    }

    func testR72AllFiveRuleVariantsStayDistinctAndStripTokens() {
        let variants = DocsRule.allCases
        XCTAssertEqual(variants.count, 5)
        XCTAssertEqual(Set(variants.map(\.token)).count, 5)
        for rule in variants {
            let plain = DocsRule.plain("Before \(rule.token) After")
            XCTAssertEqual(plain, "Before --- After")
            XCTAssertFalse(plain.contains("[[VERITAS_DIVIDER"))
        }
    }

    func testR72IndentingMiddleLinkedNumberedListPreservesLinkAndRenumbers() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let body = NSMutableAttributedString(string: "1. First\n2. Second\n3. Third")
        body.addAttribute(.link, value: url, range: NSRange(location: 12, length: 6)) // "Second"
        let index = TextBlockIndex(body.string)
        var typing = [NSAttributedString.Key: Any]()
        _ = DocsLists.apply(body, index: index, selection: NSRange(location: 12, length: 0),
                            kind: nil, indent: 1, toggle: false, typing: &typing)
        XCTAssertEqual(body.string, "1. First\n1. Second\n2. Third")
        let second = (body.string as NSString).range(of: "Second")
        XCTAssertEqual(body.attribute(.link, at: second.location, effectiveRange: nil) as? URL, url)
    }
}
