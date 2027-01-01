import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsWritingR72Tests: XCTestCase {
    @MainActor
    func testAaCaretTargetsHeadingWithoutStylingNextParagraph() {
        let title = NSMutableAttributedString(string: "Name\nBody", attributes: [.font: UIFont.systemFont(ofSize: 15)])
        let first = NSRange(location: 0, length: 4)
        title.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 23), range: first)
        let caret = NSRange(location: 3, length: 0)
        XCTAssertEqual(DocsStyleScope.headingRange(caret, in: title, command: .toggleItalic), first)
        XCTAssertNil(DocsStyleScope.headingRange(first, in: title, command: .toggleItalic))
        XCTAssertNil(DocsStyleScope.headingRange(NSRange(location: 6, length: 0), in: title, command: .toggleBold))
        XCTAssertNil(DocsStyleScope.headingRange(caret, in: title, command: .indent(1)))
        XCTAssertGreaterThan(DocsStyleScope.rowMetrics(.heading2).gap, DocsStyleScope.rowMetrics(.body).gap)
    }

    @MainActor
    func testSoftBreakKeepsOneHeadingOwner() {
        let text = "Hi\u{2028}longer body\r\nNext"
        let index = TextBlockIndex(text)
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 23)])
        XCTAssertEqual(index.blocks.count, 2)
        let range = TextBlockSnapshot.headingContent(index.range(0), in: text as NSString)
        XCTAssertEqual(range, NSRange(location: 0, length: 14))
        for span in [NSRange(location: 0, length: 2), NSRange(location: 3, length: 11)] {
            rich.addAttribute(.font, value: UIFont.systemFont(ofSize: 23), range: range)
            rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 23), range: span)
            let snapshot = TextBlockSnapshot(noteID: UUID(), index: index, rich: rich, caret: 4)
            XCTAssertEqual(snapshot.levels[0], span.length == 2 ? nil : 2)
            XCTAssertEqual(TextDocBlockStyle.exitsHeading(rich, range: range, fallback: nil), span.length == 11)
            XCTAssertEqual(index.index(at: 1), index.index(at: 4))
        }
    }

    @MainActor
    func testHeadingAgreementAcrossMixedRunsAndSeparators() {
        let text = "abcdefghij\r\nnext"
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 23)])
        let index = TextBlockIndex(text, saved: nil)
        for span in [NSRange(location: 1, length: 9), NSRange(location: 0, length: 1),
                     NSRange(location: 0, length: 5), NSRange(location: 0, length: 6)] {
            rich.addAttribute(.font, value: UIFont.systemFont(ofSize: 23), range: index.range(0))
            rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 23), range: span)
            let snap = TextBlockSnapshot(noteID: UUID(), index: index, rich: rich, caret: 0)
            XCTAssertEqual(snap.levels[0], span.length > 5 ? 2 : nil)
            XCTAssertEqual(TextDocBlockStyle.exitsHeading(rich, range: NSRange(location: 0, length: 10),
                fallback: nil), snap.levels[0] != nil)
        }
    }

    func testPhase2ReflowUsesStableBlockAndOnlyRevealsObscuredCaret() throws {
        let blocks = [TextBlock(), TextBlock()]
        let index = TextBlockIndex("one\ntwo", saved: blocks)
        let anchor = try XCTUnwrap(DocsViewportAnchor(location: 5, index: index, screenY: 70))
        let moved = TextBlockIndex("prefix one\ntwo", saved: blocks)
        XCTAssertEqual(anchor.resolve(moved), 12)
        XCTAssertNil(anchor.resolve(TextBlockIndex("one", saved: [blocks[0]])))
        let visible = CGRect(x: 0, y: 100, width: 400, height: 200)
        let line = CGRect(x: 20, y: 180, width: 2, height: 20)
        XCTAssertEqual(anchor.delta(line, visible, .zero, reflow: true), 10)
        XCTAssertEqual(anchor.delta(line, visible, .zero, reflow: false), 0)
        XCTAssertEqual(anchor.delta(line.offsetBy(dx: 0, dy: 110), visible, .zero, reflow: false), 10)
    }

    func testAuditCustomInkAndMixedHeadingReturn() {
        let gray = UIColor(white: 0.14, alpha: 1)
        let rich = NSMutableAttributedString(string: "sample", attributes: [
            .font: UIFont.systemFont(ofSize: 24), .foregroundColor: gray
        ])
        let output = DocsPaste.prepare(rich, paper: .white, defaults: [.foregroundColor: UIColor.black], match: false)
        XCTAssertEqual(output.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, gray)
        XCTAssertFalse(DocsPaste.automatic(UIColor(white: 0.94, alpha: 1)))
        XCTAssertTrue(DocsPaste.automatic(.label))
        let all = NSRange(location: 0, length: rich.length)
        XCTAssertFalse(TextDocBlockStyle.exitsHeading(rich, range: all, fallback: nil))
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 28), range: NSRange(location: 1, length: 5))
        XCTAssertTrue(TextDocBlockStyle.exitsHeading(rich, range: all, fallback: nil))
    }

    func testPhase2PasteRespectsPaperRichRunsAndMatchingStyle() {
        let rich = NSMutableAttributedString(string: "ABCDEF🌊")
        rich.addAttribute(.foregroundColor, value: UIColor.black, range: NSRange(location: 0, length: 4))
        rich.addAttribute(.foregroundColor, value: UIColor.red, range: NSRange(location: 1, length: 1))
        rich.addAttribute(.link, value: "https://example.org", range: NSRange(location: 2, length: 1))
        rich.addAttribute(.backgroundColor, value: UIColor.yellow, range: NSRange(location: 3, length: 1))
        let defaults: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: UIColor.white]
        let output = DocsPaste.prepare(rich, paper: .black, defaults: defaults, match: false)
        XCTAssertEqual(output.string, rich.string)
        let lines = NSMutableAttributedString(string: "one\r\ntwo\r")
        lines.addAttribute(.link, value: "link", range: NSRange(location: 5, length: 3))
        let normalized = DocsPaste.normalizedLines(lines)
        XCTAssertEqual(normalized.string, "one\ntwo\n")
        XCTAssertEqual(normalized.attribute(.link, at: 4, effectiveRange: nil) as? String, "link")
        for (index, color) in [UIColor.white, .red, .black, .black, .white, .white, .white].enumerated() {
            XCTAssertEqual(output.attribute(.foregroundColor, at: index, effectiveRange: nil) as? UIColor, color)
        }
        XCTAssertNotNil(output.attribute(.link, at: 2, effectiveRange: nil))
        XCTAssertEqual(rich.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .black)
        let matched = DocsPaste.prepare(rich, paper: .white, defaults: [.foregroundColor: UIColor.blue], match: true)
        XCTAssertEqual(matched.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? UIColor, .blue)
        XCTAssertNotNil(matched.attribute(.backgroundColor, at: 3, effectiveRange: nil))
    }

    func testPhase2SelectionAndPaletteStayInsideTheirOwner() {
        let text = "one two\nthree" as NSString
        XCTAssertTrue(DocsStyleScope.wholeRows(NSRange(location: 3, length: 0), text))
        XCTAssertFalse(DocsStyleScope.wholeRows(NSRange(location: 0, length: 3), text))
        XCTAssertTrue(DocsStyleScope.wholeRows(NSRange(location: 0, length: 7), text))
        XCTAssertTrue(DocsStyleScope.wholeRows(NSRange(location: 0, length: 8), text))
        XCTAssertFalse(DocsStyleScope.wholeRows(NSRange(location: 4, length: 9), text))
        XCTAssertEqual(DocsStyleScope.clamp(CGSize(width: 800, height: -500),
            panel: CGSize(width: 400, height: 200), pane: CGSize(width: 600, height: 350)),
            CGSize(width: 100, height: -150))
    }

    func testPhase2StyleRolesAndNestedListExit() {
        for role in TextDocBlockStyle.allCases where role != .monospaced {
            let font = role.isDefaultBold ? UIFont.boldSystemFont(ofSize: role.defaultFontSize)
                                          : UIFont.systemFont(ofSize: role.defaultFontSize)
            XCTAssertEqual(TextDocBlockStyle.resolved(font), role)
        }
        let paragraph = NSMutableParagraphStyle()
        DocsLists.set(2, on: paragraph)
        let text = NSMutableAttributedString(string: "1. ", attributes: [.paragraphStyle: paragraph])
        var typing: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph]
        var caret = NSRange(location: text.length, length: 0)
        for depth in [1, 0] {
            caret = DocsLists.apply(text, index: TextBlockIndex(text.string), selection: caret,
                                    indent: -1, typing: &typing)
            XCTAssertEqual(DocsLists.depth(typing[.paragraphStyle] as? NSParagraphStyle), depth)
        }
        _ = DocsLists.apply(text, index: TextBlockIndex(text.string), selection: caret,
                            kind: .plain, typing: &typing)
        XCTAssertEqual(text.string, "")
    }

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
