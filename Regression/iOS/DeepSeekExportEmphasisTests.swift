import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekExportEmphasisTests: XCTestCase {
    func testMarkdownPreservesScopedInlineEmphasis() throws {
        let text = "plain bold italic strike"
        let ns = text as NSString
        let rich = NSMutableAttributedString(string: text)
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 14), range: ns.range(of: " bold "))
        rich.addAttribute(.font, value: UIFont.italicSystemFont(ofSize: 14), range: ns.range(of: "italic"))
        rich.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: ns.range(of: "strike"))
        var note = VeritasDocument(title: "Emphasis", layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = [TextBlock()]
        let snapshot = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(text, saved: note.textBlocks),
                                         rich: rich, caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: note, snapshot: snapshot, route: DocsPageRoute()))
        let payload = DocsExportPayload(source: source,
                                        options: DocsExportOptions(scope: .wholeDocument, format: .markdown),
                                        includeSubpages: false, previews: [:])
        let markdown = payload.text(.markdown)
        XCTAssertTrue(markdown.contains("**bold**"))
        XCTAssertTrue(markdown.contains("*italic*"))
        XCTAssertTrue(markdown.contains("~~strike~~"))
        XCTAssertTrue(markdown.contains("plain "))
        XCTAssertTrue(markdown.contains("plain **bold** *italic* ~~strike~~"))
    }
}
