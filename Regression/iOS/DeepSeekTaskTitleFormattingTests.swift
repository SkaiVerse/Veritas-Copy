import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekTaskTitleFormattingTests: XCTestCase {
    func testPrefixInsertionKeepsLinkOnOriginalWord() throws {
        let rich = NSMutableAttributedString(string: "○ 📚 Read doc today")
        let link = TextBlockAddress(noteID: UUID(), blockID: UUID())
        rich.addAttribute(.link, value: link.url, range: (rich.string as NSString).range(of: "doc"))
        var note = VeritasDocument(title: "Tasks", layoutMode: .textDocument, richBodyPlainText: rich.string)
        let index = TextBlockIndex(rich.string)
        note.textBlocks = index.blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 0)
        var draft = TextTaskDraft(snapshot)
        draft.editedTitle = "Before lunch 📚 Read doc today"
        let saved = try draft.applying(to: note, snapshot: snapshot)
        let body = try NSAttributedString(data: XCTUnwrap(saved.richBodyRTFData),
                                          options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        let range = (body.string as NSString).range(of: "doc")
        guard range.location != NSNotFound else { return XCTFail("Missing linked word") }
        var linked: [NSRange] = []
        body.enumerateAttribute(.link, in: NSRange(location: 0, length: body.length)) { value, span, _ in
            if value != nil { linked.append(span) }
        }
        XCTAssertEqual(linked, [range])
    }

    func testEditingTaskTitlePreservesLinkAndEmphasis() throws {
        let text = "○ Read doc"
        let ns = text as NSString
        let rich = NSMutableAttributedString(string: text)
        let titleRange = ns.range(of: "Read doc")
        let link = TextBlockAddress(noteID: UUID(), blockID: UUID())
        rich.addAttribute(.link, value: link.url, range: titleRange)
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 15.5), range: titleRange)
        var note = VeritasDocument(title: "Tasks", layoutMode: .textDocument, richBodyPlainText: text)
        let index = TextBlockIndex(rich.string)
        note.textBlocks = index.blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 0)
        var draft = TextTaskDraft(snapshot)
        draft.editedTitle = "Read guide"
        let saved = try draft.applying(to: note, snapshot: snapshot)
        XCTAssertEqual(saved.richBodyPlainText, "○ Read guide")
        let body = try NSAttributedString(data: XCTUnwrap(saved.richBodyRTFData),
                                          options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        XCTAssertEqual(body.string.trimmingCharacters(in: .newlines), "○ Read guide")
        let range = (body.string as NSString).range(of: "Read guide")
        guard range.location != NSNotFound else { return XCTFail("Missing title") }
        XCTAssertNotNil(body.attribute(.link, at: NSMaxRange(range) - 1, effectiveRange: nil))
        XCTAssertNotNil(body.attribute(.link, at: range.location, effectiveRange: nil))
        let font = try XCTUnwrap(body.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }
}
