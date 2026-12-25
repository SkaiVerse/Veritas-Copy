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
    func testPageRouteResolvesThreeLevelsByIdentityAndRecoversParent() throws {
        var blocks = [TextBlock(kind: .page), TextBlock(kind: .page, depth: 1),
                      TextBlock(kind: .page, depth: 2), TextBlock(depth: 3), TextBlock()]
        blocks[1].card = TextPageCard()
        let index = TextBlockIndex("Same\nSame\nSame\nBody\nEnd", saved: blocks)
        var path = DocsPageRoute()
        let root = DocsPageFlow(index, route: path)
        XCTAssertEqual(root.visible, [0, 4])
        XCTAssertFalse(root.allows(index.range(2), in: index))
        path.reveal(blocks[0].id, in: index, enter: true)
        let first = DocsPageFlow(index, route: path)
        XCTAssertEqual(first.visible, [0, 1])
        XCTAssertEqual(first.heights[1], 144)
        path.reveal(blocks[3].id, in: index, enter: false)
        XCTAssertEqual(path.path, blocks.prefix(3).map(\.id))
        let child = DocsPageFlow(index, route: path)
        XCTAssertEqual(child.visible, [2, 3])
        XCTAssertTrue(child.allows(NSRange(location: index.starts[3], length: 1), in: index))
        let removed = TextBlockIndex("Same\nSame\nEnd", saved: [blocks[0], blocks[1], blocks[4]])
        XCTAssertTrue(path.reconcile(removed))
        XCTAssertEqual(path.current, blocks[1].id)
        XCTAssertFalse(path.reconcile(removed))
        XCTAssertTrue(path.reconcile(TextBlockIndex("End", saved: [blocks[4]])))
        XCTAssertNil(path.current)
        XCTAssertTrue(DocsPageFlow(index, route: path, enabled: false).suppressed.isEmpty)
    }

    @MainActor
    func testBackRestoresParentSelectionAfterChildGrows() {
        let rows = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let body = UITextView()
        body.text = "Page\nShort\nAfter"
        let original = TextBlockIndex(body.text, saved: rows)
        body.selectedRange = NSRange(location: original.starts[2] + 1, length: 3)
        let saved = DocsPagePosition(note: UUID(), block: rows[0].id, body: body, index: original)
        body.text = "Page\nA much longer child\nAfter"
        let next = TextBlockIndex(body.text, saved: rows)
        saved.restore(body, index: next, route: DocsPageRoute())
        XCTAssertEqual(body.selectedRange, NSRange(location: next.starts[2] + 1, length: 3))
    }

    @MainActor
    func testFoldHidesAnchorsAndRejectsDropsUntilReveal() throws {
        let (note, session) = example()
        let index = session.snapshot.index
        let ids = index.blocks.map(\.id)
        var route = DocsPageRoute()
        route.folded.insert(ids[0])
        let flow = DocsPageFlow(index, route: route)
        XCTAssertEqual(flow.visible, [0, 5])
        XCTAssertTrue(flow.hidden.contains(4))
        XCTAssertTrue(flow.suppressed.contains(index.starts[3]))
        let frames = index.blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 60, width: 300, height: 32) }
        let spec = TextDocAnchoredObject(id: note.tables[0].id, charIndex: index.starts[4], height: 72, gap: 10)
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [spec], tops: [:], zoom: 1, flow: flow)
        XCTAssertEqual(layout.rows.map(\.id), [ids[0], ids[5]])
        XCTAssertNil(layout.drop(CGPoint(x: 20, y: 125), pick: layout.pick([ids[5]])))
        XCTAssertEqual(layout.drop(CGPoint(x: 20, y: 16), pick: layout.pick([ids[5]]))?.destination, .inside(ids[0]))
        route.reveal(ids[4], in: index, enter: false)
        XCTAssertTrue(route.folded.isEmpty)
        XCTAssertEqual(route.path, [ids[2]])
        XCTAssertEqual(DocsPageFlow(index, route: route).visible, [2, 3, 4])
    }

    @MainActor
    func testLinksToPageIncludeLocalNestedSourceAndExcludeOtherPages() throws {
        var note = VeritasDocument(title: "Doc", layoutMode: .textDocument)
        let pages = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(kind: .page)]
        note.textBlocks = pages
        let text = NSMutableAttributedString(string: "From\nLink\nTo")
        let url = TextBlockAddress(noteID: note.id, blockID: pages[2].id).url
        text.addAttribute(.link, value: url, range: NSRange(location: 5, length: 4))
        note = try TextBlockRTF.saving(text, into: note)
        let rows = try TextBlockBacklink.rows(in: note, to: note.id, page: pages[2].id)
        XCTAssertEqual(rows.map(\.title), ["Doc › From"])
        XCTAssertEqual(rows.map(\.id.source.blockID), [pages[1].id])
        XCTAssertTrue(try TextBlockBacklink.rows(in: note, to: note.id, page: pages[0].id).isEmpty)
        XCTAssertTrue(try TextBlockBacklink.rows(in: note, to: note.id).isEmpty)
    }

    @MainActor
    func testCardAssetsAndNativeArchiveKeepPageIdentity() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\nBody")
        var page = TextBlock(kind: .page)
        var style = TextPageCard()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VeritasLibraryStore(rootDirectory: folder)
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 24)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        }
        let name = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "png")
        style.backgroundFilename = name
        page.card = style
        note.textBlocks = [page, TextBlock(depth: 1)]
        XCTAssertTrue(PDFAndExportManager.referencedAssetNames(in: note).contains(name))
        try store.saveDocument(note)
        _ = store.cleanUpUnusedAssets()
        let bundled = try PDFAndExportManager.exportVeritasArchive(document: note, assetDirectory: store.assetDirectory(for: note.id))
        let restored = try PDFAndExportManager.importVeritasArchive(from: bundled)
        XCTAssertEqual(restored.assets[name], bytes)
        XCTAssertEqual(restored.document.textBlocks, note.textBlocks)
        page.card = nil
        note.textBlocks?[0] = page
        XCTAssertFalse(PDFAndExportManager.referencedAssetNames(in: note).contains(name))
        style.backgroundFilename = nil
        note.textBlocks?[0].card = style
        let archive = try PDFAndExportManager.exportVeritasArchive(document: note)
        let decoded = try PDFAndExportManager.importVeritasArchive(from: archive).document
        XCTAssertEqual(decoded.textBlocks, note.textBlocks)
    }

    @MainActor
    func testDirectSweepPickAndLegalIndicators() throws {
        let (note, session) = example()
        let index = session.snapshot.index
        let frames = index.blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 40, width: 300, height: 30) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [], tops: [:], zoom: 2)
        let ids = index.blocks.map(\.id)
        XCTAssertEqual(layout.initial, ids[4])
        let swept = layout.sweep([ids[5]], from: 3, through: 1)
        XCTAssertEqual(swept, [ids[1], ids[2], ids[3], ids[5]])
        XCTAssertEqual(layout.sweep(swept, from: 1, through: 3), [ids[5]])
        let selected = layout.pick(swept)
        XCTAssertEqual(selected.count, 3)
        XCTAssertTrue(selected.covered.contains(4))
        XCTAssertNil(layout.drop(CGPoint(x: 2, y: 165), pick: selected))
        XCTAssertNil(layout.drop(CGPoint(x: -1, y: 15), pick: selected))
        let last = layout.pick([ids[5]])
        let inside = try XCTUnwrap(layout.drop(CGPoint(x: 2, y: 94), pick: last))
        XCTAssertEqual(inside.destination, .inside(ids[2]))
        XCTAssertTrue(inside.inside)
        XCTAssertEqual(inside.rect, frames[2])
        let above = try XCTUnwrap(layout.drop(CGPoint(x: 35, y: 82), pick: last))
        XCTAssertEqual(above.destination, .before(ids[2]))
        XCTAssertEqual(above.rect.height, 1)
        let below = try XCTUnwrap(layout.drop(CGPoint(x: 32, y: 108), pick: last))
        XCTAssertEqual(below.destination, .before(ids[3]))
        XCTAssertFalse(below.inside)
        XCTAssertNil(layout.drop(CGPoint(x: 50, y: 260), pick: last))
    }

    @MainActor
    func testDirectTableKeepsTextLinkAndRejectsStaleOwner() throws {
        let (source, session) = example()
        var note = source
        let snapshot = session.snapshot
        let index = snapshot.index
        let frames = index.blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 80, width: 300, height: 20) }
        let table = note.tables[0]
        let spec = TextDocAnchoredObject(id: table.id, charIndex: try XCTUnwrap(table.anchorCharIndex), height: 50, gap: 5)
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [spec], tops: [table.id: 345], zoom: 1, requested: table.id)
        XCTAssertEqual(layout.initial, table.id)
        XCTAssertEqual(layout.hit(CGPoint(x: 90, y: 375)), 5)
        let pick = layout.pick([table.id])
        XCTAssertEqual(pick.count, 1)
        XCTAssertTrue(pick.roots.isEmpty)
        XCTAssertEqual(layout.pick([table.id, index.blocks[4].id]).count, 1)
        XCTAssertTrue(layout.accepts(note, revision: 9))
        XCTAssertFalse(layout.accepts(note, revision: 10))
        let plan = try TextBlockPlan(index, selected: pick.roots, objects: pick.objects,
                                     action: .move(.before(index.blocks[2].id)))
        let edited = try TextBlockRTF.applying(plan, rich: snapshot.rich, to: note, foreground: .black)
        let body = try DocsInsertionBody(edited, focus: plan.destinationID, caret: 0, dark: false, width: 300)
        XCTAssertEqual(edited.tables[0].id, table.id)
        XCTAssertEqual(edited.tables[0].anchorCharIndex, body.index.starts[2])
        XCTAssertEqual(body.index.blocks[5].id, index.blocks[4].id)
        XCTAssertNotNil(body.rich.attribute(.link, at: body.index.starts[5], effectiveRange: nil))
        note.tables[0].isLocked = true
        XCTAssertFalse(layout.accepts(note, revision: 9))
        let locked = try DocsDirectLayout(session: session, note: note, text: frames,
                                         placements: [spec], tops: [table.id: 345], zoom: 1)
        XCTAssertTrue(locked.blocked(locked.pick([index.blocks[0].id])))
        XCTAssertNil(locked.drop(CGPoint(x: 20, y: 4), pick: pick))
        XCTAssertThrowsError(try DocsDirectLayout(session: session, note: note, text: frames,
                                                 placements: [spec], tops: [:], zoom: 1))
    }

    @MainActor
    func testDirectMeasuresLiveTextKitIncludingFinalBlank() throws {
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 220, height: 400))
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 23, left: 5, bottom: 10, right: 5)
        view.text = "First\nSecond\n"
        view.layoutIfNeeded()
        let index = TextBlockIndex(view.text)
        let rects = try DocsDirectLayout.measure(view, index: index, width: 220)
        XCTAssertEqual(rects.count, 3)
        XCTAssertGreaterThanOrEqual(rects[0].minY, 22)
        XCTAssertGreaterThan(rects[1].minY, rects[0].minY)
        XCTAssertGreaterThan(rects[2].minY, rects[1].minY)
        XCTAssertGreaterThan(rects[2].height, 0)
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
