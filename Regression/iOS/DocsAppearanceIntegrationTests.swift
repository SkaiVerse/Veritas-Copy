import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsAppearanceIntegrationTests: XCTestCase {
    @MainActor
    func testInheritedInkKeepsDistinctExplicitColor() {
        let previous = UIColor(red: 0.45, green: 0.1, blue: 0.2, alpha: 1)
        XCTAssertTrue(DocsPageLayout.inheritsInk(previous, previous: previous))
        XCTAssertTrue(DocsPageLayout.inheritsInk(DocsWritingPalette.defaultInk(dark: true), previous: nil))
        XCTAssertFalse(DocsPageLayout.inheritsInk(.blue, previous: previous))
    }

    func testGradientDirectionRoundTripAndLegacyDefault() throws {
        var style = try JSONDecoder().decode(TextPageStyle.self, from: Data("{}".utf8))
        XCTAssertNil(style.gradientDirection)
        style.gradientDirection = .rising
        let saved = try JSONEncoder().encode(style)
        XCTAssertEqual(try JSONDecoder().decode(TextPageStyle.self, from: saved).gradientDirection, .rising)
    }

    func testLibraryPreviewSkipsChildMediaAndTracksUTF16() {
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "🖋\r\nhidden\u{2028}child\u{2029}Root")
        doc.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let rows = DocsLibraryPreview.rows(doc)
        XCTAssertEqual(rows.map(\.text), ["🖋", "Root"])
        XCTAssertEqual(rows.last?.offsets.location, (doc.richBodyPlainText as NSString).range(of: "Root").location)
        doc.richBodyPlainText = String(repeating: "A", count: 4000)
        XCTAssertEqual(DocsLibraryPreview.rows(doc).first?.text.count, 512)
    }

    func testShortPaneNeverCoversSlashCaret() {
        let caret = CGRect(x: 42, y: 93, width: 2, height: 20)
        let pane = CGSize(width: 420, height: 210)
        let frame = DocsInsertLayout.frame(caret: caret, pane: pane, height: 390, compact: false)
        XCTAssertFalse(frame.intersects(caret))
        XCTAssertGreaterThan(frame.height, 55)
        let keyboard = CGRect(x: 0, y: 116, width: 420, height: 94)
        let moved = DocsInsertLayout.frame(caret: caret, pane: pane, height: 390, compact: false, keyboard: keyboard)
        XCTAssertFalse(moved.intersects(keyboard))
        XCTAssertLessThan(moved.maxY, caret.minY)
    }

    @MainActor
    func testBoardAnchorIsIndependentOfTextAbove() throws {
        let board = TextBlock(content: .whiteboard(UUID()))
        var index = TextBlockIndex("", saved: [board])
        index.replace(NSRange(location: 0, length: 0), with: "Why?\n")
        XCTAssertNil(index.blocks[0].content)
        XCTAssertEqual(index.blocks[1].id, board.id)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Why?\n")
        note.textBlocks = index.blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index,
                                         rich: NSAttributedString(string: note.richBodyPlainText), caret: 5)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 5)
        let card = TextDocAnchoredObject(id: board.id, charIndex: -1, height: 180, gap: 16)
        let frames = [CGRect(x: 0, y: 0, width: 320, height: 20), CGRect(x: 0, y: 22, width: 320, height: 20)]
        let layout = try DocsDirectLayout(session: session, note: note, text: frames, placements: [card],
                                          tops: [board.id: 58], zoom: 1, flow: DocsPageFlow(index, route: DocsPageRoute()))
        let row = try XCTUnwrap(layout.rows.first { $0.id == board.id })
        XCTAssertEqual(row.rect, CGRect(x: 0, y: 58, width: 320, height: 180))
    }
}
