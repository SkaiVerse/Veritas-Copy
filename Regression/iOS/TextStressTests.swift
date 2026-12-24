import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextStressTests: XCTestCase {
    @MainActor
    func testDenseAnchorsSkipFloatingAndUnchangedContent() throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        let rect = RectD(x: 1, y: 0, width: 120, height: 40)
        var map: [UUID: CGFloat] = [:]
        for i in 0..<1000 {
            let image = VeritasImageObject(assetFilename: "fixture", rect: rect, placement: .anchored, anchorCharIndex: i)
            note.images.append(image)
            map[image.id] = CGFloat(i * 100 + 1)
            map[UUID()] = 99 // Content cards are layout-only.
        }
        let floating = VeritasImageObject(assetFilename: "float", rect: rect)
        note.images.append(floating)
        map[floating.id] = 123
        let table = VeritasTableObject(rect: rect, rows: 1, columns: 1, placement: .anchored, anchorCharIndex: 2)
        note.tables = [table]
        map[table.id] = 540
        let copy = try XCTUnwrap(TextDocAnchoredObject.applying(map, to: note))
        XCTAssertEqual(copy.images[999].rect.y, 99901)
        XCTAssertEqual(copy.tables[0].rect.y, 540)
        XCTAssertEqual(copy.images.last, floating)
        XCTAssertEqual(note.images[999].rect.y, 0)
        map[table.id] = 540.25
        XCTAssertNil(TextDocAnchoredObject.applying(map, to: copy))
    }

    @MainActor
    func testRichSourceExpansionKeepsStylesAndTerminators() {
        let lines = (0..<2000).map { "Item \($0) 🖋" }
        let blocks = lines.indices.map { TextBlock(content: .code(.plain, "source-\($0)")) }
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: lines.joined(separator: "\r\n"))
        note.textBlocks = blocks
        let original = NSMutableAttributedString(string: note.richBodyPlainText)
        let finalTitle = (original.string as NSString).range(of: lines.last!)
        original.addAttribute(.foregroundColor, value: UIColor.orange, range: finalTitle)
        TextContentRenderer.expand(original, document: note) { NSAttributedString(string: $0.source) }
        let expected = lines.indices.map { lines[$0] + "\nsource-\($0)" }.joined(separator: "\r\n")
        XCTAssertEqual(original.string, expected)
        let newTitle = (original.string as NSString).range(of: lines.last!)
        XCTAssertEqual(original.attribute(.foregroundColor, at: newTitle.location, effectiveRange: nil) as? UIColor, .orange)
    }

    @MainActor
    func testBudgetForDenseStructuredUndo() {
        let draft = NSMutableAttributedString(string: "Old text")
        let retained = TextDocUndoSnapshot(attributedText: draft, selectedRange: NSRange(location: 0, length: 0),
                                           typingAttributes: [:])
        draft.mutableString.setString("Changed")
        XCTAssertEqual(retained.attributedText.string, "Old text")
        let code = TextBlock(content: .code(.plain, String(repeating: "x", count: 8192)))
        let snapshot = TextDocUndoSnapshot(attributedText: NSAttributedString(string: "Fixture"),
                                           selectedRange: NSRange(location: 0, length: 0), typingAttributes: [:],
                                           textBlocks: Array(repeating: code, count: 256))
        XCTAssertGreaterThanOrEqual(snapshot.estimatedBytes, 8192 * 256)
        var stack = Array(repeating: snapshot, count: 300)
        trimUndoHistory(&stack, estimatedBytes: { $0.estimatedBytes })
        XCTAssertEqual(stack.count, veritasUndoMemoryBudgetBytes / snapshot.estimatedBytes)
        var small = Array(0..<300)
        trimUndoHistory(&small) { _ in 1 }
        XCTAssertEqual(small, Array(50..<300))
        trimUndoHistory(&small) { _ in veritasUndoMemoryBudgetBytes + 1 }
        XCTAssertEqual(small, [299])
    }
}
