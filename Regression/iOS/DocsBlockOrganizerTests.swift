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
    func testParentReturnRejectsHiddenDeletedAndSplitGraphemeCarets() {
        let rows = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let body = UITextView()
        body.text = "Page\nBody\nAB"
        let index = TextBlockIndex(body.text, saved: rows)
        body.selectedRange = NSRange(location: index.starts[2] + 1, length: 0)
        let saved = DocsPagePosition(note: UUID(), block: rows[0].id, body: body, index: index, resumeTyping: true)
        XCTAssertFalse(saved.resumeTyping, "A detached editor cannot request keyboard restoration")
        XCTAssertEqual(saved.restore(body, index: index, route: DocsPageRoute()), body.selectedRange)
        var route = DocsPageRoute()
        route.reveal(rows[0].id, in: index, enter: true)
        XCTAssertNil(saved.restore(body, index: index, route: route))
        body.text = "Page\nBody\n🌊"
        XCTAssertNil(saved.restore(body, index: TextBlockIndex(body.text, saved: rows), route: DocsPageRoute()))
        body.text = "Page\nBody"
        let removed = TextBlockIndex(body.text, saved: Array(rows.prefix(2)))
        XCTAssertNil(saved.restore(body, index: removed, route: DocsPageRoute()))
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
    func testBreakSelectionFollowsRenderedGutterInsteadOfEmptyOwner() throws {
        let blocks = [TextBlock(content: .pageBreak), TextBlock()]
        let text = "\nAfter"
        let index = TextBlockIndex(text, saved: blocks)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index,
                                         rich: NSAttributedString(string: text), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        for width: CGFloat in [320, 600] {
            let sheets = DocsSheetGeometry(width: width)
            for paged in [true, false] {
                let height = paged ? TextBlockContent.pageBreak.previewHeight : DocsPageBreakLayout.cutHeight
                let item = TextDocAnchoredObject(id: blocks[0].id, charIndex: -1, height: height,
                                                 gap: 8, sheetStride: paged ? sheets.stride : 0)
                let center = paged ? sheets.stride - sheets.margin - DocsPageBreakLayout.sheetGap / 2
                                   : 108 + height / 2
                let frames = [CGRect(x: 0, y: 76, width: width, height: 24),
                              CGRect(x: 0, y: sheets.stride + 15, width: width, height: 24)]
                let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                                  placements: [item], tops: [item.id: 108],
                                                  zoom: 1.5, columnWidth: width)
                let band = layout.rows[0].rect
                XCTAssertEqual(band.midY, center, accuracy: 0.01)
                XCTAssertEqual(band.height, height)
                XCTAssertEqual(band, item.selectionFrame(top: 108, columnWidth: width))
                XCTAssertEqual(layout.selectionHit(CGPoint(x: width / 2, y: center)), 0)
                XCTAssertNil(layout.hit(CGPoint(x: width / 2, y: 85)))
            }
        }
    }

    @MainActor
    func testBreakGutterSelectionAndDeletePlanKeepNeighborIdentity() throws {
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
        let text = "Before\n\nAfter"
        let index = TextBlockIndex(text, saved: blocks)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15)])
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: index.starts[1])
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: index.starts[1])
        XCTAssertEqual(session.initial, 1)
        XCTAssertEqual(session.snapshot.index.blocks[1].content, .pageBreak)
        for width: CGFloat in [320, 600] {
            for paged in [true, false] {
                let sheets = DocsSheetGeometry(width: width)
                let height = paged ? TextBlockContent.pageBreak.previewHeight : DocsPageBreakLayout.cutHeight
                let item = TextDocAnchoredObject(id: blocks[1].id, charIndex: -1, height: height,
                                                 gap: 8, sheetStride: paged ? sheets.stride : 0)
                let center = paged ? sheets.stride - sheets.margin - DocsPageBreakLayout.sheetGap / 2
                                   : 108 + height / 2
                let frames = [CGRect(x: 0, y: 10, width: width, height: 24),
                              CGRect(x: 0, y: 76, width: width, height: 24),
                              CGRect(x: 0, y: sheets.stride + 15, width: width, height: 24)]
                let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                                  placements: [item], tops: [item.id: 108],
                                                  zoom: 1.5, columnWidth: width)
                let band = layout.rows.first { $0.id == blocks[1].id }?.rect
                let rect = try XCTUnwrap(band)
                XCTAssertEqual(rect.midY, center, accuracy: 0.01)
                let hit = try XCTUnwrap(layout.selectionHit(CGPoint(x: width / 2, y: center)))
                XCTAssertEqual(layout.rows[hit].id, blocks[1].id)
            }
        }
        let deletion = try TextBlockPlan(index, first: blocks[1].id, action: .delete)
        let trimmed = try TextBlockRTF.applying(deletion, rich: rich, to: note, foreground: .black)
        let next = TextBlockIndex(trimmed.richBodyPlainText, saved: trimmed.textBlocks)
        XCTAssertEqual(next.blocks.map(\.id), [blocks[0].id, blocks[2].id])
        XCTAssertTrue(trimmed.richBodyPlainText.hasPrefix("Before"))
        XCTAssertTrue(trimmed.richBodyPlainText.hasSuffix("After"))
        XCTAssertEqual(trimmed.textBlocks?.count, 2)
        XCTAssertNil(trimmed.textBlocks?.first(where: { $0.content == .pageBreak }))
    }

    @MainActor
    func testSelectionUsesPlacedBoundsInsteadOfAnEmptyAnchorAcrossSheets() throws {
        let blocks = [TextBlock(), TextBlock()]
        let text = "\nAfter"
        let index = TextBlockIndex(text, saved: blocks)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: text), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let frames = [CGRect(x: 0, y: 10, width: 600, height: 24), CGRect(x: 0, y: 842, width: 600, height: 24)]
        let placement = UUID()
        for box in [CGRect(x: 0, y: 0, width: 250, height: 110), CGRect(x: 120, y: 0, width: 360, height: 120)] {
            let spec = TextDocAnchoredObject(id: placement, charIndex: 0, height: box.height,
                                             gap: 12, horizontalFrame: box)
            let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                              placements: [spec], tops: [placement: 700], zoom: 1,
                                              requested: placement, columnWidth: 600)
            XCTAssertEqual(layout.initial, blocks[0].id)
            XCTAssertEqual(layout.pick([layout.initial]).roots, [blocks[0].id])
            XCTAssertEqual(layout.rows[0].rect, box.offsetBy(dx: 0, dy: 700))
            XCTAssertNil(layout.hit(CGPoint(x: 20, y: 390)))
            XCTAssertNil(layout.selectionHit(CGPoint(x: box.maxX + 50, y: 760)))
            XCTAssertEqual(layout.selectionHit(CGPoint(x: box.midX, y: 760)), 0)
        }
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
    func testB01PageSelectionUsesRenderedBoundsAcrossWidthsAndTerminalBlank() throws {
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 17, left: 0, bottom: 0, right: 0)
        for title in ["Leaf", ""] {
            view.text = "Root\nBranch\n" + title
            view.layoutIfNeeded()
            var rows = [TextBlock(kind: .section), TextBlock(kind: .section, depth: 1),
                        TextBlock(kind: .page, depth: 2)]
            for compact in [false, true] {
                rows[2].card = compact ? TextPageCard() : nil
                let index = TextBlockIndex(view.text, saved: rows)
                let flow = DocsPageFlow(index, route: DocsPageRoute())
                XCTAssertEqual(flow.insets[2], 42)
                for width in [CGFloat(600), 240, 70] {
                    let rect = try DocsDirectLayout.measure(view, index: index, width: width, flow: flow)[2]
                    let expectedLeft = min(42, width - 44)
                    let available = width - expectedLeft
                    XCTAssertEqual(rect.minX, expectedLeft)
                    XCTAssertEqual(rect.width, compact ? min(252, available) : available)
                    XCTAssertLessThanOrEqual(rect.maxX, width)
                    XCTAssertEqual(rect.height, compact ? 140 : 52)
                    XCTAssertEqual(rect.midY, flow.previewFrame(at: 2, card: rows[2].card,
                                                               top: rect.minY - 2, columnWidth: width).midY)
                }
            }
        }
    }

    @MainActor
    func testB01WrappedPullAndFinalBandShareContentFrame() throws {
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 215, height: 120))
        view.textContainerInset = UIEdgeInsets(top: 13, left: 0, bottom: 0, right: 32)
        view.font = UIFont.systemFont(ofSize: 19)
        view.text = "First\n" + String(repeating: "Wrapped 🌱 text ", count: 8) + "\n\nEnd\n"
        view.layoutIfNeeded()
        let index = TextBlockIndex(view.text)
        let flow = DocsPageFlow(index, route: DocsPageRoute())
        view.layoutManager.ensureLayout(for: view.textContainer)
        view.contentOffset.y = 9
        let rects = try DocsDirectLayout.measure(view, index: index, width: 215, flow: flow)
        XCTAssertEqual(rects.count, 5)
        let row = try DocsDirectLayout.contentFrame(view, index: index, row: 1, width: 215, flow: flow)
        XCTAssertGreaterThan(row.height, 2 * rects[0].height)
        XCTAssertEqual(row.maxX, 215)
        XCTAssertEqual(row.offsetBy(dx: 0, dy: -view.contentOffset.y), rects[1])
        XCTAssertLessThanOrEqual(rects[1].maxY, rects[2].minY + 1)
        for x in [CGFloat(-16), 16] {
            let pull = DocsBlockPull.band(row, x: x, zoom: 1)
            XCTAssertEqual(pull.minY, row.minY)
            XCTAssertEqual(pull.maxY, row.maxY)
        }
        XCTAssertGreaterThan(rects[2].height, 0)
        XCTAssertGreaterThan(rects[4].minY, rects[3].minY)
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

    @MainActor
    func testR3ActiveRowGeometryTrailingReserveAndBandClamping() throws {
        // Reserve space inside editable modern Docs columns, never in narrow or disabled modes.
        XCTAssertEqual(DocsActiveRowGeometry.trailingReserve(columnWidth: 500, zoom: 1.0, enabled: true), 32)
        XCTAssertEqual(DocsActiveRowGeometry.trailingReserve(columnWidth: 500, zoom: 1.0, enabled: false), 0)
        XCTAssertEqual(DocsActiveRowGeometry.trailingReserve(columnWidth: 140, zoom: 1.0, enabled: true), 0)

        for zoom in [CGFloat(0.5), 1.0, 2.0] {
            let row = CGRect(x: 0, y: 40, width: 420, height: 30)
            let band = try XCTUnwrap(DocsActiveRowGeometry.band(for: row, paneWidth: 1024, columnWidth: 420, zoom: zoom, sidebarInset: 0))
            // Active highlight band spans the row and the grip stays strictly inside it.
            XCTAssertEqual(band.rect, row)
            XCTAssertGreaterThanOrEqual(band.hitFrame.minX, band.rect.minX - 0.01)
            XCTAssertLessThanOrEqual(band.hitFrame.maxX, band.rect.maxX + 0.01)
            XCTAssertEqual(band.iconCenter, DocsActiveRowGeometry.circleCenter(in: row, zoom: zoom))
            XCTAssertEqual(band.hitFrame.width * zoom, 44, accuracy: 0.01)
        }
        // Invalid or empty row yields nil.
        XCTAssertNil(DocsActiveRowGeometry.band(for: .zero, paneWidth: 1024, columnWidth: 420, zoom: 1.0))
    }

    @MainActor
    func testR3SwipeBandCoversWrappedLinesAndPaddingWithoutCrossingParagraphs() {
        let firstLine = CGRect(x: 0, y: 20, width: 320, height: 22)
        let innerBand = DocsActiveRowGeometry.swipeBand(for: firstLine, spacing: 12, isLastLineOfParagraph: false)
        XCTAssertTrue(innerBand.contains(19))
        XCTAssertTrue(innerBand.contains(43))
        XCTAssertFalse(innerBand.contains(48))

        let lastLine = CGRect(x: 0, y: 44, width: 320, height: 22)
        let padded = DocsActiveRowGeometry.swipeBand(for: lastLine, spacing: 12, isLastLineOfParagraph: true, nextParagraphMinY: 78)
        XCTAssertTrue(padded.contains(71))
        XCTAssertFalse(padded.contains(78))

        // Clamp strictly before an immediately adjacent next paragraph.
        let tight = DocsActiveRowGeometry.swipeBand(for: lastLine, spacing: 12, isLastLineOfParagraph: true, nextParagraphMinY: 68)
        XCTAssertLessThan(tight.upperBound, 68)
    }

    @MainActor
    func testR3TrailingCircleHitZoneMatchesPaintedCenterAcrossZoomAndPairs() throws {
        for zoom in [CGFloat(0.5), 1.0, 2.0] {
            let row = CGRect(x: 0, y: 80, width: 360, height: 34)
            let center = DocsActiveRowGeometry.circleCenter(in: row, zoom: zoom)
            XCTAssertTrue(DocsActiveRowGeometry.hitsCircle(center, in: row, zoom: zoom))
            XCTAssertFalse(DocsActiveRowGeometry.hitsCircle(CGPoint(x: 40, y: row.midY), in: row, zoom: zoom))
            XCTAssertFalse(DocsActiveRowGeometry.hitsCircle(CGPoint(x: center.x, y: row.maxY + 10), in: row, zoom: zoom))
        }
        // Paired photo lanes share Y; each lane's trailing circle stays inside its own rect.
        let leftLane = CGRect(x: 0, y: 120, width: 170, height: 100)
        let rightLane = CGRect(x: 180, y: 120, width: 170, height: 100)
        let leftCenter = DocsActiveRowGeometry.circleCenter(in: leftLane, zoom: 1.0)
        XCTAssertTrue(DocsActiveRowGeometry.hitsCircle(leftCenter, in: leftLane, zoom: 1.0))
        XCTAssertFalse(DocsActiveRowGeometry.hitsCircle(leftCenter, in: rightLane, zoom: 1.0))
    }

    @MainActor
    func testR3DirectMultiSelectParentChildDedupSweepReversalAndCancel() throws {
        let (note, session) = example()
        let index = session.snapshot.index
        let ids = index.blocks.map(\.id)
        let frames = index.blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 40, width: 320, height: 30) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames, placements: [], tops: [:], zoom: 1.0)

        // Selecting both parent (0) and descendants (1, 2, 3, 4) counts only the single root.
        let deduped = layout.pick([ids[0], ids[1], ids[2], ids[4]])
        XCTAssertEqual(deduped.count, 1)
        XCTAssertEqual(deduped.roots, [ids[0]])
        XCTAssertEqual(deduped.covered, IndexSet(integersIn: 0...4))

        // Nonconsecutive selection counts each root once.
        let disjoint = layout.pick([ids[1], ids[5]])
        XCTAssertEqual(disjoint.count, 2)

        // Sweep down then reverse back restores initial selection.
        let base: Set<UUID> = [ids[1]]
        let forward = layout.sweep(base, from: 2, through: 4)
        XCTAssertEqual(forward, [ids[1], ids[2], ids[3], ids[4]])
        let reversed = layout.sweep(forward, from: 2, through: 4)
        XCTAssertEqual(reversed, base)
    }

    @MainActor
    func testR3DirectInvalidDropTargetsAndSingleUndoGroupMove() throws {
        let (note, session) = example()
        let index = session.snapshot.index
        let ids = index.blocks.map(\.id)
        let frames = index.blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 50, width: 320, height: 36) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames, placements: [], tops: [:], zoom: 1.0)

        // Cannot drop parent onto itself or into its own descendant.
        let parentPick = layout.pick([ids[0]])
        XCTAssertNil(layout.drop(CGPoint(x: 80, y: frames[0].midY), pick: parentPick))
        XCTAssertNil(layout.drop(CGPoint(x: 80, y: frames[2].midY), pick: parentPick))
        // Cannot drop outside X bounds.
        XCTAssertNil(layout.drop(CGPoint(x: -10, y: frames[5].midY), pick: parentPick))
        XCTAssertNil(layout.drop(CGPoint(x: 400, y: frames[5].midY), pick: parentPick))

        // Mixed disjoint roots move in one TextBlockPlan (one undo step) preserving IDs.
        let mixed = layout.pick([ids[1], ids[5]])
        XCTAssertEqual(mixed.count, 2)
        let plan = try TextBlockPlan(index, selected: mixed.roots, objects: mixed.objects, action: .move(.before(ids[0])))
        let moved = try TextBlockRTF.applying(plan, rich: session.snapshot.rich, to: note, foreground: .black)
        let movedIndex = TextBlockIndex(moved.richBodyPlainText, saved: moved.textBlocks)
        XCTAssertEqual(Set(movedIndex.blocks.map(\.id)), Set(ids))
        XCTAssertEqual(movedIndex.blocks.count, ids.count)
    }

    @MainActor
    func testB04CaretSwipeChangesOnlyTheActiveParagraphWithinBounds() throws {
        let text = "Before\nA😀 line\nAfter"
        let storage = NSTextStorage(string: text)
        let index = TextBlockIndex(text)
        let caret = NSRange(location: 10, length: 0)
        var typing = [NSAttributedString.Key: Any]()
        XCTAssertNil(DocsBlockSession.indentationStep(direction: -1, depth: 0))
        XCTAssertNil(DocsBlockSession.indentationStep(direction: 1, depth: 8))
        XCTAssertNil(DocsBlockSession.indentationStep(direction: 0, depth: 4))
        for sign in [1, -1] {
            let depth = sign == 1 ? 0 : 1
            let step = try XCTUnwrap(DocsBlockSession.indentationStep(direction: sign, depth: depth))
            XCTAssertEqual(DocsLists.apply(storage, index: index, selection: caret, indent: step, typing: &typing), caret)
            XCTAssertEqual(storage.string, text)
            for row in 0...2 {
                let style = storage.attribute(.paragraphStyle, at: index.starts[row], effectiveRange: nil)
                XCTAssertEqual(DocsLists.depth(style as? NSParagraphStyle), row == 1 ? depth + sign : 0)
            }
        }
    }

    @MainActor
    func testR3SwipeEligibilityProtectsActiveRowEdgesSelectionAndIME() {
        // Both swipe directions allowed on inactive row while another row is focused.
        for vx in [CGFloat(-160), CGFloat(160)] {
            XCTAssertTrue(DocsBlockSession.maySwipeBlock(
                start: 120, width: 768, velocity: CGPoint(x: vx, y: 12),
                selected: NSRange(location: 0, length: 0), marked: false,
                bodyFocused: true, touchedRow: 2, caretRow: 0, enabled: true
            ))
        }
        // Reject vertical scroll intent, active row, screen edges, text selection, IME, and disabled mode.
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 768, velocity: CGPoint(x: 60, y: 120),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: true, touchedRow: 2, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 768, velocity: CGPoint(x: 160, y: 0),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: true, touchedRow: 0, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 12, width: 768, velocity: CGPoint(x: 160, y: 0),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: false, touchedRow: 0, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 756, width: 768, velocity: CGPoint(x: -160, y: 0),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: false, touchedRow: 0, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 768, velocity: CGPoint(x: 160, y: 0),
            selected: NSRange(location: 1, length: 4), marked: false,
            bodyFocused: true, touchedRow: 2, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 768, velocity: CGPoint(x: 160, y: 0),
            selected: NSRange(location: 0, length: 0), marked: true,
            bodyFocused: true, touchedRow: 2, caretRow: 0, enabled: true
        ))
    }

    @MainActor
    func testB02PullTracksInitialTouchBeforeRecognitionOnBothSides() {
        var contact = DocsPullOrigin()
        for sign: CGFloat in [-1, 1] {
            for reported: CGFloat in [0, 4, 12] {
                contact.touch(CGPoint(x: 130, y: 60))
                let motion = contact.begin(at: CGPoint(x: 130 + sign * 12, y: 62),
                                           translation: CGPoint(x: sign * reported, y: 0), velocity: .zero)
                XCTAssertTrue(DocsBlockPull.horizontal(motion))
                XCTAssertEqual(contact.start, CGPoint(x: 130, y: 60))
                let travel = contact.delta(CGPoint(x: sign * (reported + 24), y: 0))
                XCTAssertEqual(travel, CGPoint(x: sign * 36, y: 2))
                XCTAssertTrue(DocsBlockPull.engages(travel))
                XCTAssertFalse(DocsBlockPull.engages(contact.delta(CGPoint(x: sign * (reported - 12), y: -2))))
            }
        }
        contact.touch(CGPoint(x: 1, y: 22))
        let vertical = contact.begin(at: CGPoint(x: 2, y: 36), translation: .zero, velocity: CGPoint(x: 90, y: 0))
        XCTAssertFalse(DocsBlockPull.horizontal(vertical))
        XCTAssertEqual(contact.start?.x, 1)
    }

    func testFastFlickSettlesFromTheTouchedSideAndRemovalCollapses() {
        let row = CGRect(x: 30, y: 85, width: 300, height: 28)
        for right in [false, true] {
            let edge = CGRect(x: right ? row.maxX : row.minX, y: row.minY, width: 0, height: row.height)
            let flick = DocsBlockPull.settle(row: row, fromRight: right, removing: false, committed: true,
                                              presented: nil, current: row)
            XCTAssertEqual(flick.start, edge)
            XCTAssertEqual(flick.end, row)
            let partial = DocsBlockPull.band(row, x: right ? -18 : 18, zoom: 1)
            let drag = DocsBlockPull.settle(row: row, fromRight: right, removing: false, committed: true,
                                             presented: partial, current: row)
            XCTAssertEqual(drag.start, partial)
            let removal = DocsBlockPull.settle(row: row, fromRight: right, removing: true, committed: true,
                                                presented: nil, current: row)
            XCTAssertEqual(removal.start, row)
            XCTAssertEqual(removal.end, edge)
            let cancel = DocsBlockPull.settle(row: row, fromRight: right, removing: false, committed: false,
                                               presented: nil, current: partial)
            XCTAssertEqual(cancel.start, partial)
            XCTAssertEqual(cancel.end, edge)
        }
    }

    @MainActor
    func testB02PullFeedbackTracksReversalAndCleansUp() throws {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let row = CGRect(x: 42, y: 42, width: 315, height: 72)
        let feedback = DocsPullFeedback()
        for removing in [false, true] {
            for x: CGFloat in [10, 18, 0, -18, -36] {
                feedback.show(in: host, row: row, x: x, zoom: 1, removing: removing)
                XCTAssertEqual(host.subviews.count, 1)
                let band = try XCTUnwrap(host.subviews.first)
                XCTAssertFalse(band.isUserInteractionEnabled)
                let expected = UIAccessibility.isReduceMotionEnabled && x != 0
                    ? row : DocsBlockPull.band(row, x: x, zoom: 1)
                XCTAssertEqual(band.frame, expected)
                XCTAssertEqual(band.frame.maxY, row.maxY)
            }
            feedback.end(committed: removing)
            XCTAssertTrue(host.subviews.isEmpty)
        }
    }

    @MainActor
    func testB02TrackingSurvivesDriftAndResetsOnFinalReversal() {
        for sign: CGFloat in [-1, 1] {
            for zoom: CGFloat in [0.5, 1, 2] {
                var tracking = DocsBlockPull.Tracking()
                func sample(_ x: CGFloat, _ y: CGFloat = 0) -> Bool {
                    tracking.update(CGPoint(x: sign * x / zoom, y: y / zoom), zoom: zoom)
                }
                XCTAssertFalse(sample(30))
                XCTAssertTrue(sample(36))
                XCTAssertTrue(sample(29, 20))
                XCTAssertFalse(sample(17))
                XCTAssertFalse(sample(29))
                XCTAssertTrue(sample(40))
                XCTAssertFalse(sample(-22))
                XCTAssertTrue(sample(-40))
                XCTAssertFalse(sample(0))
                XCTAssertFalse(sample(44, 36))
            }
        }
    }

    @MainActor
    func testStageHoldCannotCrossRowsOrFollowScrollingContent() {
        let frame = CGRect(x: 12, y: 100, width: 280, height: 160)
        let hit = DocsStageHit(id: UUID(), frame: frame, zoom: 2)
        let point = CGPoint(x: 24, y: 102)
        XCTAssertTrue(hit.acceptsHold(from: point, at: CGPoint(x: 27, y: 106), tolerance: 10))
        XCTAssertFalse(hit.acceptsHold(from: point, at: CGPoint(x: 24, y: 99), tolerance: 10))
        XCTAssertFalse(hit.acceptsHold(from: CGPoint(x: 24, y: 99), at: point, tolerance: 10))
        XCTAssertFalse(hit.acceptsHold(from: point, at: CGPoint(x: 24, y: 108), tolerance: 10))
        XCTAssertNotEqual(hit, DocsStageHit(id: UUID(), frame: frame, zoom: 2))
        XCTAssertNotEqual(hit, DocsStageHit(id: hit.id, frame: frame.offsetBy(dx: 0, dy: 1), zoom: 2))
    }

    @MainActor
    func testStageEntryGuardsEdgesScrollAndReversePull() {
        let frame = CGRect(x: 16, y: 80, width: 280, height: 180)
        let hit = DocsStageHit(id: UUID(), frame: frame, zoom: 1)
        let middle = CGPoint(x: 112, y: 160)
        for x: CGFloat in [-46, 46] {
            let motion = CGPoint(x: x, y: 2)
            XCTAssertTrue(hit.accepts(middle, motion: motion, screenX: 120, width: 350))
            XCTAssertFalse(hit.accepts(middle, motion: motion, screenX: 10, width: 350))
            XCTAssertFalse(hit.accepts(middle, motion: motion, screenX: 340, width: 350))
            XCTAssertFalse(hit.accepts(.zero, motion: motion, screenX: 120, width: 350))
            XCTAssertFalse(hit.accepts(middle, motion: CGPoint(x: 4, y: x), screenX: 120, width: 350))
        }
    }

    @MainActor
    func testPullMirrorsInBothDirectionsAndUsesScreenDistance() {
        let box = CGRect(x: 30, y: 40, width: 300, height: 48)
        for sign: CGFloat in [-1, 1] {
            XCTAssertFalse(DocsBlockPull.engages(CGPoint(x: sign * 35, y: 1)))
            XCTAssertTrue(DocsBlockPull.engages(CGPoint(x: sign * 18, y: 1), zoom: 2))
            XCTAssertFalse(DocsBlockPull.engages(CGPoint(x: sign * 50, y: 40)))
            let partial = DocsBlockPull.band(box, x: sign * 18, zoom: 1)
            XCTAssertEqual(partial.width, 225)
            XCTAssertEqual(partial.minX, sign > 0 ? 30 : 105)
            XCTAssertEqual(DocsBlockPull.band(box, x: sign * 60, zoom: 1), box)
        }
    }

    @MainActor
    func testSwipeContinuesOnlyInItsOwnSelectionSurface() {
        let layout = UUID()
        XCTAssertTrue(DocsBlockSession.acceptsSwipe(enter: true, active: nil, current: nil))
        XCTAssertTrue(DocsBlockSession.acceptsSwipe(enter: false, active: layout, current: layout))
        XCTAssertFalse(DocsBlockSession.acceptsSwipe(enter: false, active: layout, current: nil))
        XCTAssertFalse(DocsBlockSession.acceptsSwipe(enter: true, active: layout, current: UUID()))
        XCTAssertFalse(DocsBlockSession.acceptsSwipe(enter: true, active: nil, current: layout))
        XCTAssertFalse(DocsBlockSession.acceptsSwipe(enter: false, active: nil, current: nil))
    }

    @MainActor
    func testB03DisappearingPaneReleasesOnlyItsOwnDocsDrag() {
        let tracker = VeritasFingerModifierTracker.shared
        let range = DocsDragLease()
        let photo = DocsDragLease()
        defer { range.end(); photo.end() }
        XCTAssertFalse(tracker.isActivelyResizingElement)
        let lift = DocsDirectResizeLocks.acquire()
        range.begin()
        range.begin()
        DocsDirectResizeLocks.release(lift)
        XCTAssertTrue(tracker.isActivelyResizingElement)
        photo.begin()
        range.end()
        range.end()
        XCTAssertTrue(tracker.isActivelyResizingElement)
        photo.end()
        XCTAssertFalse(tracker.isActivelyResizingElement)
    }

    @MainActor
    func testB03ReflowKeepsSparseIDsAndRetiresOldGesture() throws {
        let body = "ONE\nSKIP\nTHREE"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        let blocks = [TextBlock(), TextBlock(), TextBlock()]
        note.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        func layout(_ width: CGFloat) throws -> DocsDirectLayout {
            let frames = blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 44, width: width, height: 32) }
            return try DocsDirectLayout(session: session, note: note, text: frames, placements: [], tops: [:],
                                        zoom: 1, columnWidth: width)
        }
        let start = try layout(600)
        let narrow = try layout(310)
        let selected: Set<UUID> = [blocks[0].id, blocks[2].id]
        XCTAssertTrue(narrow.preserves(selected, from: start))
        XCTAssertFalse(narrow.preserves(selected.union([UUID()]), from: start))
        XCTAssertFalse(DocsBlockSession.acceptsSwipe(enter: false, active: start.id, current: narrow.id))
        XCTAssertNil(narrow.hit(CGPoint(x: 400, y: 10)))
        XCTAssertEqual(narrow.pick(selected).count, 2)
    }

    @MainActor
    func testActiveHorizontalPullContinuesAcrossRowsAndRestoresSparseMembership() throws {
        let (note, session) = example()
        let blocks = session.snapshot.index.blocks
        let frames = blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 42, width: 320, height: 30) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [], tops: [:], zoom: 1)
        let ids = blocks.map(\.id)
        let sparse: Set<UUID> = [ids[1], ids[3], ids[5]]
        for sign: CGFloat in [-1, 1] {
            var motion = DocsBlockPull.Tracking()
            var current = sparse
            func pull(_ dx: CGFloat, to end: Int) -> Set<UUID> {
                let dy = frames[end].midY - frames[1].midY
                _ = motion.update(CGPoint(x: sign * dx, y: dy), zoom: 1)
                current = layout.pullSelection(sparse, from: 1,
                    at: CGPoint(x: 160 + sign * dx, y: frames[end].midY), tracking: motion, previous: current)
                return current
            }
            XCTAssertEqual(pull(15, to: 2), sparse)
            XCTAssertEqual(pull(40, to: 1), [ids[3], ids[5]])
            XCTAssertEqual(pull(40, to: 3), [ids[5]])
            XCTAssertEqual(pull(36, to: 2), [ids[3], ids[5]])
            XCTAssertEqual(pull(0, to: 1), sparse)
            _ = motion.update(CGPoint(x: sign * 40, y: 0), zoom: 1)
            let expanded = layout.pullSelection([ids[5]], from: 1, at: CGPoint(x: 160, y: frames[3].midY),
                                                 tracking: motion, previous: [ids[5]])
            XCTAssertEqual(expanded, [ids[1], ids[2], ids[3], ids[5]])
        }
    }

    @MainActor
    func testPhase3SweepBridgesGapsAndOmitsMiddleRow() throws {
        let blocks = [TextBlock(), TextBlock(), TextBlock(), TextBlock()]
        let body = "RED1\nOMIT2\nBLUE3\nEnd"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let frames = blocks.indices.map { CGRect(x: 0, y: CGFloat($0) * 42, width: 320, height: 30) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [], tops: [:], zoom: 1)
        let ids = blocks.map(\.id)
        // 12 pt gap between RED1 (maxY=30) and OMIT2 (minY=42) must stay continuous during sweep.
        XCTAssertNil(layout.hit(CGPoint(x: 40, y: 36)))
        XCTAssertNil(layout.selectionHit(CGPoint(x: 40, y: 36)))
        XCTAssertEqual(layout.selectionHit(CGPoint(x: 304, y: 32)), 0)
        XCTAssertEqual(layout.selectionHit(CGPoint(x: 304, y: 40)), 1)
        XCTAssertNotNil(layout.sweepRow(at: CGPoint(x: 40, y: 36)))
        XCTAssertNotNil(layout.sweepRow(at: CGPoint(x: 344, y: 15)))
        let range = layout.sweep([], from: 0, through: 2)
        XCTAssertEqual(range, [ids[0], ids[1], ids[2]])
        let sparse = layout.sweep(range, from: 1, through: 1)
        for x: CGFloat in [-48, 48] {
            let delta = CGPoint(x: x, y: 4)
            XCTAssertEqual(layout.pull(range, at: 1, translation: delta), sparse)
            XCTAssertEqual(layout.pull(sparse, at: 1, translation: delta), range)
            XCTAssertEqual(layout.pull(range, at: 1, translation: .zero), range)
            XCTAssertTrue(layout.pull([ids[0]], at: 0, translation: delta).isEmpty)
        }
        // The final touch moves to another row without a changed callback.
        for x: CGFloat in [-24, 120] {
            let last = layout.entrySelection(from: 0, at: CGPoint(x: x, y: 111), offsetY: 16,
                                             engaged: false, previous: [ids[0]])
            XCTAssertEqual(last, range)
            let returned = CGPoint(x: x, y: 29)
            XCTAssertEqual(layout.entrySelection(from: 0, at: returned, offsetY: 16,
                                                  engaged: true, previous: last), [ids[0]])
            XCTAssertTrue(layout.entrySelection(from: 0, at: returned, offsetY: 16,
                                                 engaged: false, previous: last).isEmpty)
            XCTAssertEqual(layout.entrySelection(from: 2, at: returned, offsetY: 16,
                                                  engaged: false, previous: [ids[2]]), range)
        }
        XCTAssertEqual(layout.entrySelection(from: 0, at: CGPoint(x: 700, y: 800), offsetY: 16,
                                              engaged: false, previous: range), range)
        XCTAssertEqual(sparse, [ids[0], ids[2]])
        XCTAssertEqual(layout.pick(sparse).count, 2)
        XCTAssertTrue(layout.sweep([ids[0]], from: 0, through: 0).isEmpty)
    }

    @MainActor
    func testPhase3IndentedGuideAndPhotoBesidePairingRules() throws {
        let section = TextBlock(kind: .section, depth: 0)
        let child = TextBlock(depth: 1)
        let trailingText = TextBlock(depth: 0)
        let body = "Section\nChild\nOther"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [section, child, trailingText]
        let index = TextBlockIndex(body, saved: [section, child, trailingText])
        let imgA = VeritasImageObject(assetFilename: "a.png", rect: RectD(x: 0, y: 0, width: 160, height: 100),
                                      placement: .anchored, anchorCharIndex: index.starts[1])
        let imgB = VeritasImageObject(assetFilename: "b.png", rect: RectD(x: 0, y: 0, width: 160, height: 100),
                                      placement: .anchored, anchorCharIndex: index.starts[2])
        note.images = [imgA, imgB]
        let visible: Set<UUID> = [imgA.id, imgB.id]
        let pairedTrailing = try XCTUnwrap(DocsPhotoRows.pair(dragged: imgB.id, beside: imgA.id, trailing: true,
                                                              images: note.images, visible: visible))
        XCTAssertEqual(pairedTrailing.map(\.id), [imgA.id, imgB.id])
        XCTAssertNotNil(pairedTrailing[0].groupID)
        XCTAssertEqual(pairedTrailing[0].groupID, pairedTrailing[1].groupID)
        XCTAssertEqual(pairedTrailing[1].anchorCharIndex, imgA.anchorCharIndex)
        let pairedLeading = try XCTUnwrap(DocsPhotoRows.pair(dragged: imgB.id, beside: imgA.id, trailing: false,
                                                             images: note.images, visible: visible))
        XCTAssertEqual(pairedLeading.map(\.id), [imgB.id, imgA.id])
        XCTAssertNil(DocsPhotoRows.pair(dragged: imgA.id, beside: imgA.id, trailing: true, images: note.images, visible: visible))
        XCTAssertNil(DocsPhotoRows.pair(dragged: imgB.id, beside: imgA.id, trailing: true, images: pairedTrailing, visible: visible))
        var locked = note.images
        locked[0].isLocked = true
        XCTAssertNil(DocsPhotoRows.pair(dragged: imgB.id, beside: imgA.id, trailing: true, images: locked, visible: visible))

        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 3, offset: 0)
        let flow = DocsPageFlow(index, route: DocsPageRoute())
        let frames = [
            CGRect(x: 21, y: 0, width: 320, height: 24),
            CGRect(x: 21, y: 32, width: 320, height: 24),
            CGRect(x: 0, y: 180, width: 340, height: 24),
        ]
        let placements = [
            TextDocAnchoredObject(id: imgA.id, charIndex: index.starts[1], height: 90, gap: 8),
            TextDocAnchoredObject(id: imgB.id, charIndex: index.starts[2], height: 90, gap: 8),
        ]
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: placements, tops: [imgA.id: 62, imgB.id: 210], zoom: 1, flow: flow)
        let childDrop = try XCTUnwrap(layout.drop(CGPoint(x: 40, y: 34), pick: layout.pick([trailingText.id])))
        XCTAssertFalse(childDrop.inside)
        XCTAssertNil(childDrop.beside)
        XCTAssertEqual(childDrop.rect.minX, flow.insets[1] ?? 0)

        let besideDrop = try XCTUnwrap(layout.drop(CGPoint(x: 310, y: 100), pick: layout.pick([imgB.id])))
        XCTAssertEqual(besideDrop.beside, .init(target: imgA.id, trailing: true))
        XCTAssertGreaterThan(besideDrop.rect.height, besideDrop.rect.width)
    }

    @MainActor
    func testPhase3DirectRouteOwnershipAndNoOpDrop() throws {
        let page = TextBlock(kind: .page, depth: 0)
        let child = TextBlock(depth: 1)
        let outside = TextBlock(depth: 0)
        let body = "Child\nInside\nOutside"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [page, child, outside]
        let index = TextBlockIndex(body, saved: [page, child, outside])
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 5, offset: 0)
        let route = DocsPageRoute()
        let frames = [
            CGRect(x: 0, y: 0, width: 320, height: 56),
            CGRect(x: 21, y: 60, width: 299, height: 24),
            CGRect(x: 0, y: 92, width: 320, height: 24),
        ]
        let layout = try DocsDirectLayout(session: session, note: note, text: frames,
                                          placements: [], tops: [:], zoom: 1, flow: DocsPageFlow(index, route: route), route: route)
        XCTAssertEqual(layout.route, route)
        let moveIn = try TextBlockPlan(index, first: outside.id, action: .move(.inside(page.id)))
        XCTAssertEqual(moveIn.parts.map(\.block.id), [page.id, child.id, outside.id])
        XCTAssertEqual(moveIn.parts[2].block.depth, 1)
        XCTAssertNil(route.current) // Explicit-open rule: moving into Child never opens it automatically.
        XCTAssertThrowsError(try TextBlockPlan(index, first: child.id, action: .move(.inside(page.id)))) { error in
            XCTAssertEqual(error as? TextBlockError, .invalidDestination)
        }
    }
}
