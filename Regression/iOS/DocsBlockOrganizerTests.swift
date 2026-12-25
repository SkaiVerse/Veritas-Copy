import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsBlockOrganizerTests: XCTestCase {
    @MainActor
    private func example() -> (VeritasDocument, DocsBlockSession) {
        let text = "Section\nDetails\nChild\nBreak\n😀 Target\nAfter"
        let blocks = [TextBlock(kind: .section), TextBlock(depth: 1),
                      TextBlock(kind: .page, depth: 1), TextBlock(depth: 2, content: .pageBreak),
                      TextBlock(depth: 2), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        note.tables = [.init(rect: RectD(x: 0, y: 0, width: 300, height: 80),
                             placement: .anchored, anchorCharIndex: index.starts[4] + 2)]
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15)])
        let address = TextBlockAddress(noteID: note.id, blockID: blocks[0].id)
        rich.addAttribute(.link, value: address.url, range: NSRange(location: index.starts[4], length: 2))
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 0)
        return (note, DocsBlockSession(snapshot, note: note, revision: 9, offset: index.starts[4] + 2))
    }

    @MainActor
    func testVisibleGapsRejectFoldsPageBreaksAndStaleNeighbors() throws {
        let (_, session) = example()
        let snapshot = session.snapshot
        let index = snapshot.index
        let root = DocsTextBoundaries(index, rows: snapshot.rows(page: nil, folded: [index.blocks[0].id]))
        XCTAssertNil(root.gap(before: 1))
        XCTAssertNil(root.gap(before: 5))
        let child = DocsTextBoundaries(index, rows: snapshot.rows(page: 2, folded: []))
        XCTAssertNil(child.gap(before: 4))
        XCTAssertNil(child.gap(before: 5))
        let body = DocsTextBoundaries(index)
        XCTAssertNil(body.gap(before: 3))
        XCTAssertNil(body.gap(before: 4))
        let gap = try XCTUnwrap(body.gap(before: 1))
        XCTAssertTrue(gap.matches(index))
        XCTAssertFalse(gap.matches(TextBlockIndex(snapshot.rich.string)))
        var changed = index
        changed.replace(NSRange(location: 0, length: 0), with: "X")
        XCTAssertFalse(gap.matches(changed))
        let range = NSRange(location: 2, length: index.starts[5] - 2)
        let message = try XCTUnwrap(root.impact(range, in: snapshot.rich, anchors: [UUID(): index.starts[4]],
                                               folded: [index.blocks[0].id]))
        XCTAssertTrue(message.contains("folded"))
        XCTAssertTrue(message.contains("Anchored"))
        XCTAssertTrue(message.contains("page breaks"))
    }

    @MainActor
    func testNativeRangePreservesComposedTextAndRecognizesForeignAttachments() {
        let text = "First\ne\u{301}\u{1F30A} שלום\nThird"
        let rich = NSMutableAttributedString(string: text)
        let index = TextBlockIndex(text)
        let body = DocsTextBoundaries(index)
        let range = NSRange(location: 2, length: index.starts[2])
        XCTAssertTrue(DocsTextBoundaries.complete(range, in: text as NSString))
        for split in [1, 3] {
            let half = NSRange(location: index.starts[1] + split, length: 1)
            XCTAssertFalse(DocsTextBoundaries.complete(half, in: text as NSString))
        }
        XCTAssertNil(body.impact(range, in: rich, anchors: [:], folded: []))
        rich.addAttribute(.attachment, value: NSTextAttachment(), range: NSRange(location: 3, length: 1))
        XCTAssertNotNil(body.impact(range, in: rich, anchors: [:], folded: []))
    }

    func testImagePreviewTracksFlowAndRejectsStaleOwners() {
        let image = VeritasImageObject(assetFilename: "preview", rect: RectD(x: 30, y: 5, width: 120, height: 90),
                                       placement: .anchored, anchorCharIndex: 0)
        var note = VeritasDocument(layoutMode: .textDocument)
        note.images = [image]
        var move = DocsImageDraft(note: note.id, image: image, resize: false, startY: 150)
        XCTAssertNil(move.destination(in: note))
        move.update(CGSize(width: 500, height: 10), width: 300)
        XCTAssertEqual(move.rect.x, 180)
        XCTAssertEqual(move.rect.y, 160)
        XCTAssertEqual(move.destination(in: note), 0)
        var size = DocsImageDraft(note: note.id, image: image, resize: true, startY: 150)
        size.update(CGSize(width: 40, height: 300), width: 300)
        XCTAssertEqual(size.rect.height, 120)
        XCTAssertEqual(note.images, [image])
        note.images[0].isLocked = true
        XCTAssertNil(size.destination(in: note))
        note.images = [image]
        note.renewIdentityForCopy()
        XCTAssertNil(move.destination(in: note))
    }

    @MainActor
    func testSwipeEligibility() {
        func eligible(_ x: CGFloat = 120, _ y: CGFloat = 20, selected: Int = 0,
                      marked: Bool = false, editing: Bool = false, enabled: Bool = true) -> Bool {
            DocsBlockSession.maySwipe(start: x, width: 320, velocity: CGPoint(x: -80, y: y),
                                      selected: NSRange(location: 3, length: selected), marked: marked,
                                      editing: editing, enabled: enabled)
        }
        XCTAssertTrue(eligible())
        XCTAssertFalse(eligible(120, 120))
        XCTAssertFalse(eligible(5))
        XCTAssertFalse(eligible(312))
        XCTAssertFalse(eligible(selected: 1))
        XCTAssertFalse(eligible(marked: true))
        XCTAssertFalse(eligible(editing: true))
        XCTAssertFalse(eligible(enabled: false))
    }

    @MainActor
    func testFoldsPagePathSearchAndPaneOwnership() {
        let (note, session) = example()
        let snapshot = session.snapshot
        let index = snapshot.index
        let root = DocsBlockRows(snapshot.rows(page: nil, folded: [index.blocks[0].id]), limit: 6)
        XCTAssertEqual(root.rows, [0, 5])
        XCTAssertEqual(root.hidden(after: 0), 4)
        XCTAssertEqual(session.initial, 4)
        XCTAssertEqual(session.pages(containing: session.initial), [2])
        XCTAssertEqual(session.matches("target"), [4])
        XCTAssertEqual(session.matches("table"), [4])
        XCTAssertEqual(snapshot.rows(page: 2, folded: []), [3, 4])
        XCTAssertEqual(snapshot.rich.string, note.richBodyPlainText)
        XCTAssertTrue(session.accepts(note, revision: 9))
        XCTAssertFalse(session.accepts(note, revision: 10))
        var moved = note
        moved.tables[0].anchorCharIndex = 0
        XCTAssertFalse(session.accepts(moved, revision: 9))
        var other = note
        other.renewIdentityForCopy()
        XCTAssertFalse(session.accepts(other, revision: 9))
    }

    @MainActor
    func testInsertionLineMatchesDropAndSkipsSelectedDescendants() throws {
        let (_, session) = example()
        let index = session.snapshot.index
        var frames = [Int: CGRect]()
        for i in 0..<6 { frames[i] = CGRect(x: 0, y: CGFloat(i * 60), width: 300, height: 60) }
        let last = try TextBlockSelection(index, from: 5, to: 5)
        let group = try TextBlockSelection(index, from: 0, to: 0)
        func drop(_ y: CGFloat, _ selection: TextBlockSelection, expanded: Set<Int> = []) -> DocsBlockDrop? {
            DocsBlockDrop.resolve(CGPoint(x: 100, y: y), frames: frames, index: index, selection: selection, expanded: expanded)
        }
        XCTAssertNil(drop(-10, last))
        XCTAssertNil(drop(220, group))
        XCTAssertNil(drop(350, last))
        XCTAssertNil(drop(55, last))
        XCTAssertNil(drop(55, last, expanded: [0, 5]))
        XCTAssertEqual(drop(10, last)?.destination, .before(index.blocks[0].id))
        XCTAssertEqual(drop(55, last, expanded: [0, 1])?.destination, .before(index.blocks[1].id))
        XCTAssertEqual(drop(350, group)?.destination, .after(index.blocks[5].id))
    }

    @MainActor
    func testMoveFoldedSubtreeAndRoundTrip() throws {
        let (note, session) = example()
        let snap = session.snapshot
        let index = snap.index
        let plan = try TextBlockPlan(index, first: index.blocks[0].id, action: .move(.after(index.blocks[5].id)))
        let moved = try TextBlockRTF.applying(plan, rich: snap.rich, to: note, foreground: .black)
        let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(moved))
        let rich = try NSAttributedString(data: XCTUnwrap(restored.richBodyRTFData),
                                          options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let newIndex = TextBlockIndex(rich.string, saved: restored.textBlocks)
        XCTAssertEqual(newIndex.blocks.map(\.id), plan.parts.map(\.block.id))
        XCTAssertEqual(newIndex.blocks[4].content, .pageBreak)
        XCTAssertEqual(restored.tables[0].anchorCharIndex, newIndex.starts[5] + 2)
        let link = rich.attribute(.link, at: newIndex.starts[5], effectiveRange: nil)
        let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
        XCTAssertEqual(try TextBlockAddress(url: XCTUnwrap(url))?.blockID, index.blocks[0].id)
        let deletion = try TextBlockPlan(newIndex, first: index.blocks[0].id, action: .delete)
        let trimmed = try TextBlockRTF.applying(deletion, rich: rich, to: restored, foreground: .black)
        XCTAssertEqual(trimmed.richBodyPlainText, "After")
        XCTAssertTrue(trimmed.tables.isEmpty)
        XCTAssertEqual(note.tables.count, 1)
    }

    @MainActor
    func testOrganizerMountDoesNotChangeTheNote() {
        let (note, session) = example()
        for reading in [true, false] {
            let view = DocsBlockOrganizer(session: session, title: "Outline", readOnly: reading, canCopy: true,
                                          folded: .constant([]), close: {}, jump: { _ in XCTFail() },
                                          copy: { _ in XCTFail() }, apply: { _ in XCTFail() }, commands: { _, _ in XCTFail() })
            let host = UIHostingController(rootView: view)
            host.view.frame = CGRect(x: 0, y: 0, width: 330, height: 580)
            host.view.layoutIfNeeded()
            XCTAssertTrue(session.accepts(note, revision: 9))
        }
    }
}
