import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsBreakR6Tests: XCTestCase {
    func testExclusionStartsExactlyAtFractionalLineEnd() {
        let fragment = CGRect(x: 0, y: 20.287109375, width: 300, height: 20.287109375)
        for inset: CGFloat in [0, 8, 12.25] {
            let top = DocsPageBreakLayout.anchorBottom(ink: fragment.insetBy(dx: 0, dy: 3),
                                                        fragment: fragment, inset: inset)
            XCTAssertEqual(top - inset, fragment.maxY, accuracy: 0.000001)
        }
    }

    @MainActor
    func testFollowingTextCannotPushTheAnchorThroughItsExclusion() throws {
        for suffix in ["B", String(repeating: "more words ", count: 140)] {
            let storage = NSTextStorage()
            let lm = NSLayoutManager()
            storage.addLayoutManager(lm)
            let container = DocsSheetContainer(size: CGSize(width: 300, height: 10000))
            lm.addTextContainer(container)
            let body = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 500), textContainer: container)
            body.font = .systemFont(ofSize: 17)
            body.text = "A\n\n" + suffix
            container.size = CGSize(width: 300, height: 10000)
            lm.ensureLayout(for: container)
            let glyph = lm.glyphIndexForCharacter(at: 2)
            let before = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let top = DocsPageBreakLayout.anchorBottom(ink: before.insetBy(dx: 0, dy: 3),
                                                       fragment: before, inset: 0)
            XCTAssertGreaterThanOrEqual(top, before.maxY)
            XCTAssertEqual(top, before.maxY, accuracy: 0.000001)
            let mark = TextDocAnchoredObject(id: UUID(), charIndex: 2, height: 72, gap: 8, isPageBreak: true)
            _ = TextDocAnchoredObject.resolve([mark], width: 300, reserveBreak: { index, bottom in
                container.reserveBreak(after: index, through: bottom)
            }, lineBottom: { _ in top }) { rect in
                XCTAssertEqual(rect, CGRect(x: 0, y: top, width: 300, height: 88))
                container.exclusionPaths = [UIBezierPath(rect: rect)]
            }
            lm.ensureLayout(for: container)
            XCTAssertEqual(lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY, before.minY, accuracy: 0.5)
            let next = lm.glyphIndexForCharacter(at: 3)
            XCTAssertGreaterThanOrEqual(lm.lineFragmentRect(forGlyphAt: next, effectiveRange: nil).minY, top + 88)
            container.resetBreaks()
            container.exclusionPaths = []
            lm.ensureLayout(for: container)
            XCTAssertEqual(lm.lineFragmentRect(forGlyphAt: next, effectiveRange: nil).minY, top, accuracy: 0.5)
        }
    }

    @MainActor
    func testPhotoRowReservesPrintedLabelsAndEveryWrappedLine() {
        let font = UIFont.italicSystemFont(ofSize: 10.5)
        let caption = String(repeating: "River trail 👣 ", count: 12)
        let width: CGFloat = 124
        let row = DocsExportRenderer.photoCaptions([nil, caption, "East"], width: width, font: font)
        XCTAssertEqual(row.labels, ["Center: " + caption, "Right: East"])
        let pair = DocsExportRenderer.photoCaptions(["", "East"], width: width, font: font)
        XCTAssertEqual(pair.labels, ["Right: East"])
        XCTAssertEqual(DocsExportRenderer.photoCaptions([nil], width: width, font: font).height, 0)
        var drawn: CGFloat = 0
        var lines = 0
        for label in row.labels {
            let value = NSAttributedString(string: label, attributes: [.font: font])
            DocsExportRenderer.visitLines(value, width: width, font: font) { _, pitch in
                lines += 1
                drawn += pitch
            }
            drawn += 4
        }
        XCTAssertGreaterThan(lines, 2)
        XCTAssertEqual(row.height, drawn)
        let page = DocsSheetGeometry(printHeight: 792, margin: 72)
        let total = 100 + 2 * DocsPhotoRows.sheetGap + drawn
        XCTAssertFalse(page.requiresNextPage(offset: page.content - total, height: total))
        XCTAssertTrue(page.requiresNextPage(offset: page.content - total + 1, height: total))
    }

    func testPrintedAnchoredFramesFollowResizesAndReserveCaptionSpace() throws {
        let group = UUID()
        var photos = [100, 300, 180].map { width -> VeritasImageObject in
            var photo = VeritasImageObject(assetFilename: "test.png",
                rect: RectD(x: 0, y: 0, width: Double(width), height: 180),
                placement: .anchored, anchorCharIndex: 0)
            photo.groupID = group
            return photo
        }
        let limit = DocsSheetGeometry(width: 504).content - 2 * DocsPhotoRows.sheetGap
        func frames() throws -> [CGRect] {
            let row = DocsPhotoRows(photos, width: 504, captions: [:])
            return try photos.map { photo in
                let slot = try XCTUnwrap(row.slots[photo.id])
                let frame = DocsPhotoRows.frame(rect: photo.rect, large: false, slot: slot,
                                                width: 504, limit: limit, caption: 20)
                XCTAssertEqual(frame.width, slot.frame.width)
                XCTAssertEqual(frame.minX, slot.frame.minX, accuracy: 0.001)
                return frame
            }
        }
        let before = try frames()
        XCTAssertLessThan(before[0].width, before[1].width)
        photos[0].rect = RectD(x: 0, y: 0, width: 400, height: 180)
        let after = try frames()
        XCTAssertGreaterThan(after[0].width, before[0].width)
        XCTAssertLessThan(after[0].height, before[0].height)
        let tall = DocsPhotoRows.frame(rect: RectD(x: 0, y: 0, width: 420, height: 1200),
                                       large: true, slot: nil, width: 504, limit: limit, caption: 80)
        XCTAssertEqual(tall.width, 504)
        XCTAssertEqual(tall.height + 80, limit)
    }

    func testEditorAndPrintableAreasAgreeAtExactFitAndOverflow() {
        let editor = DocsSheetGeometry(width: TextDocPageMetrics.textWidth)
        let letter = DocsSheetGeometry(printHeight: TextDocPageMetrics.pageHeight, margin: editor.margin)
        XCTAssertEqual(editor.content, letter.content)
        XCTAssertEqual(editor.stride - letter.stride, DocsPageBreakLayout.sheetGap)
        for offset: CGFloat in [0, 1, 32, 548, 549, 648, 650] {
            for height: CGFloat in [20, 100, 648, 900] {
                let moved = editor.start(editor.stride + offset, height: height) == 2 * editor.stride
                XCTAssertEqual(moved, letter.requiresNextPage(offset: offset, height: height))
            }
        }
        let landscape = DocsSheetGeometry(printHeight: 612, margin: 72)
        XCTAssertFalse(landscape.requiresNextPage(offset: 368, height: 100))
        XCTAssertTrue(landscape.requiresNextPage(offset: 369, height: 100))
        XCTAssertFalse(landscape.requiresNextPage(offset: 0, height: 600))
        XCTAssertTrue(landscape.requiresNextPage(offset: 1, height: 600))
    }

    func testPhase2SheetFitAndPairUseOneExclusion() {
        let page = DocsSheetGeometry(width: 504)
        XCTAssertEqual(page.content, 648)
        XCTAssertEqual(page.start(548, height: 100), 548)
        XCTAssertEqual(page.start(549, height: 100), 810)
        XCTAssertEqual(page.start(810, height: 9999), 810)
        XCTAssertFalse(page.accepts(670))
        XCTAssertTrue(page.accepts(811))
        XCTAssertEqual(page.count(648), 1)
        XCTAssertEqual(page.count(811), 2)
        let first = TextDocAnchoredObject(id: UUID(), charIndex: 2, height: 84, gap: 8)
        let second = TextDocAnchoredObject(id: UUID(), charIndex: 2, height: 84, gap: 8, rowLeader: first.id)
        var paths = [CGRect]()
        let tops = TextDocAnchoredObject.resolve([first, second], width: 504, sheets: page,
            lineBottom: { _ in 549 }, exclude: { paths.append($0) })
        XCTAssertEqual(tops[first.id], 818)
        XCTAssertEqual(tops[second.id], 818)
        XCTAssertEqual(paths, [CGRect(x: 0, y: 549, width: 504, height: 361)])
        XCTAssertEqual(page.start(1456, height: 20), 1620)
    }

    func testOpeningStartsWithContinuousPaperAndKeepsOtherGuttersOpen() {
        let first = UUID()
        let second = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 900)
        func paper(_ t: CGFloat) -> Path {
            DocsFlowPaper(boundaries: [(first, 200), (second, 520)], opening: second,
                          gap: 32, progress: t).path(in: bounds)
        }
        for x: CGFloat in [1, 210, 419] {
            XCTAssertTrue(paper(0).contains(CGPoint(x: x, y: 519)))
            XCTAssertTrue(paper(0).contains(CGPoint(x: x, y: 521)))
        }
        for t: CGFloat in [0, 0.25, 0.5, 1] {
            XCTAssertFalse(paper(t).contains(CGPoint(x: 210, y: 200)))
            XCTAssertTrue(paper(t).contains(CGPoint(x: 210, y: 217)))
        }
        XCTAssertFalse(paper(0.5).contains(CGPoint(x: 210, y: 527)))
        XCTAssertTrue(paper(0.5).contains(CGPoint(x: 210, y: 529)))
        XCTAssertFalse(paper(1).contains(CGPoint(x: 210, y: 529)))
    }

    func testActualPaperSeparatesOnlyAtTheMovingManualBoundary() {
        let id = UUID()
        let rect = CGRect(x: 0, y: 0, width: 420, height: 900)
        func paper(_ center: CGFloat, _ progress: CGFloat) -> Path {
            DocsFlowPaper(boundaries: [(id, center)], opening: id, gap: 32, progress: progress).path(in: rect)
        }
        let first = CGPoint(x: 210, y: 305)
        XCTAssertTrue(paper(300, 0).contains(first))
        XCTAssertFalse(paper(300, 1).contains(first))
        XCTAssertTrue(paper(410, 1).contains(first))
        XCTAssertFalse(paper(410, 1).contains(CGPoint(x: 210, y: 410)))
        XCTAssertTrue(paper(410, 1).contains(CGPoint(x: 210, y: 430)))
    }

    func testManualCutTracksTheActualGutterAndPagelessExclusion() {
        let sheets = DocsSheetGeometry(width: 504)
        for top: CGFloat in [0, 210, 647, 810] {
            let y = DocsPageBreakLayout.cutCenter(anchor: top + 8, padding: 8, sheets: sheets)
            XCTAssertEqual(y + sheets.margin, 792 + DocsPageBreakLayout.sheetGap / 2)
        }
        let mark = TextDocAnchoredObject(id: UUID(), charIndex: 1,
                                         height: DocsPageBreakLayout.cutHeight, gap: 8)
        var paths: [CGRect] = []
        let tops = TextDocAnchoredObject.resolve([mark], width: 504, lineBottom: { _ in 200 },
                                                  exclude: { paths.append($0) })
        XCTAssertEqual(paths.count, 1)
        XCTAssertEqual(paths.first?.height, 88)
        XCTAssertEqual(tops[mark.id], 208)
        XCTAssertEqual(DocsPageBreakLayout.cutCenter(anchor: 208, padding: 8, sheets: nil), 244)
    }

    func testPhase2BreakLandingRequiresAnEditableFollowingRow() {
        let item = TextBlock(content: .pageBreak)
        let line = TextBlock()
        XCTAssertEqual(DocsPageBreakLayout.landing(item.id, in: [item, line]), line.id)
        XCTAssertNil(DocsPageBreakLayout.landing(item.id, in: [item]))
        XCTAssertNil(DocsPageBreakLayout.landing(item.id, in: [item, TextBlock(content: .pageBreak)]))
        XCTAssertNil(DocsPageBreakLayout.landing(UUID(), in: [item, line]))
        for top: CGFloat in [809, 810, 811] {
            let distance = DocsPageBreakLayout.resolvedHeight(top: top, baseHeight: 56, sheetStride: 810)
            XCTAssertEqual(distance, top < 810 ? 1 : 56)
        }
    }

    func testR6SheetStrideMatchesUSLetterAndGap() {
        let stride = DocsPageBreakLayout.sheetStride(columnWidth: 504)
        XCTAssertEqual(stride, 792 + 18, accuracy: 0.01)
        XCTAssertEqual(DocsPageBreakLayout.sheetStride(columnWidth: 0), 0)
        XCTAssertEqual(DocsPageBreakLayout.sheetStride(columnWidth: .nan), 0)
    }

    func testR6ResolvedHeightSnapsWithoutPhantomBlankSheets() {
        let stride: CGFloat = 810
        // Mid-sheet break advances directly to top of sheet 2.
        let mid = DocsPageBreakLayout.resolvedHeight(top: 200, baseHeight: 56, sheetStride: stride)
        XCTAssertEqual(200 + mid, 810, accuracy: 0.01)

        // Break near bottom of sheet 1 still lands on sheet 2 (never skips to sheet 3!).
        let nearBottom = DocsPageBreakLayout.resolvedHeight(top: 780, baseHeight: 56, sheetStride: stride)
        XCTAssertEqual(780 + nearBottom, 810, accuracy: 0.01)

        // Break already sitting at a fresh sheet origin coalesces instead of leaving sheet 2 blank.
        let atFresh = DocsPageBreakLayout.resolvedHeight(top: 810.5, baseHeight: 56, sheetStride: stride)
        XCTAssertEqual(atFresh, 56, accuracy: 0.01)

        // Break at very top of sheet 1 (y == 0) still advances to sheet 2.
        let atRoot = DocsPageBreakLayout.resolvedHeight(top: 0, baseHeight: 56, sheetStride: stride)
        XCTAssertEqual(atRoot, 810, accuracy: 0.01)
    }

    func testR6PDFSectionsCoalesceLeadingAndConsecutiveBreaks() {
        let text = "Break0\nAlpha\nBreak1\nBreak2\nBeta\nBreak3"
        var doc = VeritasDocument(title: "Breaks", layoutMode: .textDocument, richBodyPlainText: text)
        doc.textBlocks = [
            TextBlock(content: .pageBreak),
            TextBlock(),
            TextBlock(content: .pageBreak),
            TextBlock(content: .pageBreak),
            TextBlock(),
            TextBlock(content: .pageBreak),
        ]
        // Give break titles empty strings so only Alpha and Beta carry printable text.
        let cleanText = "\nAlpha\n\n\nBeta\n"
        doc.richBodyPlainText = cleanText
        let body = NSMutableAttributedString(string: cleanText)
        let sections = TextContentRenderer.pdfSections(body, document: doc, dark: false, width: 480)
        // Expected exactly 2 sections (Alpha, Beta) — zero phantom blank sheets from leading, consecutive, or trailing breaks.
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections.map { $0.body.string.trimmingCharacters(in: .whitespacesAndNewlines) }, ["Alpha", "Beta"])
    }

    @MainActor
    func testR6MarkdownAndHTMLUseUnambiguousPageBreakMarkers() throws {
        let body = "Before\n\nAfter"
        var doc = VeritasDocument(title: "ExportBreaks", layoutMode: .textDocument, richBodyPlainText: body)
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: NSMutableAttributedString(string: body), caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap, route: DocsPageRoute(), range: nil))

        let mdOptions = DocsExportOptions(scope: .wholeDocument, format: .markdown)
        let mdPayload = DocsExportPayload(source: source, options: mdOptions, includeSubpages: true, previews: [:])
        let mdText = mdPayload.text(.markdown)
        XCTAssertEqual(TextBlockContent.pageBreak.markdown, "<!-- pagebreak -->")
        XCTAssertTrue(mdText.contains("<!-- pagebreak -->"))
        XCTAssertFalse(mdText.components(separatedBy: .newlines).contains("---"))
        XCTAssertTrue(mdPayload.text(.plain).contains("\u{000C}"))

        let htmlOptions = DocsExportOptions(scope: .wholeDocument, format: .html)
        let htmlPayload = DocsExportPayload(source: source, options: htmlOptions, includeSubpages: true, previews: [:])
        let htmlText = htmlPayload.text(.html)
        XCTAssertTrue(htmlText.contains("page-break-after:always"))
        XCTAssertTrue(htmlText.contains("break-after:page"))
        XCTAssertTrue(htmlText.contains("<hr class=\"break\">"))
    }

    func testManualBreakReturnPreservesBreakIdentityAcrossNewlines() {
        for replacement in ["\n", "\r", "\r\n", "\u{2029}"] {
            let text = "Alpha\n\nBeta"
            let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
            var index = TextBlockIndex(text, saved: blocks)
            let ns = text as NSString
            let caret = index.starts[1] - 1
            let decision = DocsPageBreakTyping.edit(
                range: NSRange(location: caret, length: 0), replacement: replacement,
                in: index, text: ns)
            guard case .replace(let range, let value, let nextCaret) = decision else {
                XCTFail("Expected explicit return edit for \(replacement.debugDescription)")
                return
            }
            XCTAssertEqual(range, NSRange(location: caret, length: 0))
            XCTAssertEqual(value, replacement == "\r" ? "\n" : replacement)
            XCTAssertEqual(nextCaret, caret + replacement.utf16.count)
            XCTAssertEqual(DocsPageBreakTyping.edit(
                range: NSRange(location: caret, length: 0), replacement: replacement,
                in: index, text: ns, marked: true), nil)
            XCTAssertEqual(DocsPageBreakTyping.edit(
                range: NSRange(location: caret, length: 0), replacement: replacement,
                in: index, text: ns, protected: [0]), DocsPageBreakTyping.Decision.stay(caret: caret))
            XCTAssertEqual(DocsPageBreakTyping.edit(
                range: NSRange(location: 0, length: 0), replacement: replacement,
                in: index, text: ns), nil)
            index.replace(range, with: value)
            let reopened = TextBlockIndex(ns.replacingCharacters(in: range, with: value), saved: index.blocks)
            XCTAssertEqual(reopened.starts, index.starts)
            XCTAssertEqual(reopened.blocks.map(\.id), index.blocks.map(\.id))
            XCTAssertEqual(index.blocks[0].id, blocks[0].id)
            XCTAssertEqual(index.blocks[2].id, blocks[1].id)
            XCTAssertEqual(index.blocks[2].content, .pageBreak)
            XCTAssertEqual(index.blocks[3].id, blocks[2].id)
            XCTAssertEqual(nextCaret, index.starts[1])
            XCTAssertNotEqual(index.blocks[1].id, blocks[0].id)
            XCTAssertNotEqual(index.blocks[1].id, blocks[1].id)
            XCTAssertNotEqual(index.blocks[1].id, blocks[2].id)
        }
    }

    func testCollapsedCaretUsesDeletionRangeOnlyForRealBackspace() {
        let text = "A\n\n\nB"
        let index = TextBlockIndex(text, saved: [TextBlock(), TextBlock(content: .pageBreak), TextBlock(), TextBlock()])
        let deletion = NSRange(location: 2, length: 1)
        func matches(_ selection: NSRange) -> Bool {
            DocsPageBreakTyping.targetsBoundary(range: deletion, selection: selection, replacement: "",
                                                in: index, text: text as NSString)
        }
        XCTAssertTrue(matches(NSRange(location: 3, length: 0)))
        XCTAssertFalse(matches(deletion))
        XCTAssertFalse(matches(NSRange(location: 2, length: 0)))
    }

    func testManualBreakBackspaceKeepsBreakAndNeighborIdentity() {
        let text = "Alpha\n\n\nBeta"
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(), TextBlock()]
        var index = TextBlockIndex(text, saved: blocks)
        let ns = text as NSString
        let deleteBreakSeparator = NSRange(location: index.starts[1], length: 1)
        let decision = DocsPageBreakTyping.edit(range: deleteBreakSeparator, replacement: "", in: index, text: ns)
        guard case .replace(let range, let value, let caret) = decision else {
            XCTFail("Expected empty row separator edit")
            return
        }
        XCTAssertEqual(value, "")
        XCTAssertEqual(range, NSRange(location: index.starts[2], length: 1))
        XCTAssertEqual(caret, index.starts[2])
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: index.starts[1], length: 1), replacement: "",
            in: index, text: ns, protected: [2]), DocsPageBreakTyping.Decision.stay(caret: index.starts[2]))
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: index.starts[1], length: 1), replacement: "",
            in: index, text: ns, visible: [0, 1, 2]), DocsPageBreakTyping.Decision.stay(caret: index.starts[2]))
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: index.starts[1], length: 1), replacement: "",
            in: index, text: ns, marked: true), nil)
        let mediaText = "Owner\u{FFFC}\n\nTarget"
        let mediaIndex = TextBlockIndex(mediaText, saved: [TextBlock(), TextBlock(content: .pageBreak), TextBlock()])
        let mediaEnd = NSMaxRange(mediaIndex.range(0)) - 1
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: mediaEnd, length: 0), replacement: "\n",
            in: mediaIndex, text: mediaText as NSString),
                       DocsPageBreakTyping.Decision.stay(caret: mediaEnd))
        let mediaBelowText = "Alpha\n\n\nBeta\u{FFFC}"
        let mediaBelowIndex = TextBlockIndex(mediaBelowText, saved: [TextBlock(), TextBlock(content: .pageBreak),
                                                                    TextBlock(), TextBlock()])
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: mediaBelowIndex.starts[1], length: 1), replacement: "",
            in: mediaBelowIndex, text: mediaBelowText as NSString),
                       DocsPageBreakTyping.Decision.stay(caret: mediaBelowIndex.starts[2]))
        index.replace(range, with: value)
        XCTAssertEqual(index.blocks.map(\.id), [blocks[0].id, blocks[1].id, blocks[3].id])
        XCTAssertEqual(index.blocks[1].content, .pageBreak)
        XCTAssertEqual((ns.replacingCharacters(in: range, with: value)), "Alpha\n\nBeta")

        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: index.starts[1], length: 1), replacement: "",
            in: index, text: "Alpha\n\nBeta" as NSString), .stay(caret: index.starts[2]))

        let consecutive = "Alpha\n\n\n\nBeta"
        let consecutiveBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(), TextBlock(), TextBlock()]
        var consecutiveIndex = TextBlockIndex(consecutive, saved: consecutiveBlocks)
        let consecutiveDecision = DocsPageBreakTyping.edit(
            range: NSRange(location: consecutiveIndex.starts[1], length: 1), replacement: "",
            in: consecutiveIndex, text: consecutive as NSString)
        guard case .replace(let nextRange, _, let nextCaret) = consecutiveDecision else {
            XCTFail("Expected consecutive empty row edit")
            return
        }
        consecutiveIndex.replace(nextRange, with: "")
        XCTAssertEqual(consecutiveIndex.blocks.map(\.id),
                       [consecutiveBlocks[0].id, consecutiveBlocks[1].id,
                        consecutiveBlocks[3].id, consecutiveBlocks[4].id])
        XCTAssertEqual(consecutiveIndex.blocks[1].content, .pageBreak)
        XCTAssertEqual(nextCaret, consecutiveIndex.starts[2])

        let trailing = "Alpha\n\n"
        let trailingBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
        let trailingIndex = TextBlockIndex(trailing, saved: trailingBlocks)
        XCTAssertEqual(DocsPageBreakTyping.edit(
            range: NSRange(location: trailingIndex.starts[1], length: 1), replacement: "",
            in: trailingIndex, text: trailing as NSString), DocsPageBreakTyping.Decision.stay(caret: trailingIndex.starts[2]))

        let leading = "\n\nAfter"
        let leadingBlocks = [TextBlock(content: .pageBreak), TextBlock(), TextBlock()]
        var leadingIndex = TextBlockIndex(leading, saved: leadingBlocks)
        let leadingDecision = DocsPageBreakTyping.edit(
            range: NSRange(location: leadingIndex.starts[0], length: 1), replacement: "",
            in: leadingIndex, text: leading as NSString)
        guard case .replace(let leadingRange, _, let leadingCaret) = leadingDecision else {
            XCTFail("Expected leading empty row edit")
            return
        }
        XCTAssertEqual(leadingRange, NSRange(location: leadingIndex.starts[1], length: 1))
        leadingIndex.replace(leadingRange, with: "")
        XCTAssertEqual(leadingIndex.blocks.map(\.id), [leadingBlocks[0].id, leadingBlocks[2].id])
        XCTAssertEqual(leadingIndex.blocks[0].content, .pageBreak)
        XCTAssertEqual(leadingCaret, leadingIndex.starts[1])
    }

    func testManualBreakHandlesUTF16ContentEnd() {
        let text = "🌊\n\nBeta"
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
        var index = TextBlockIndex(text, saved: blocks)
        let caret = index.starts[1] - 1
        let decision = DocsPageBreakTyping.edit(
            range: NSRange(location: caret, length: 0), replacement: "\n", in: index, text: text as NSString)
        guard case .replace(_, _, let nextCaret) = decision else {
            XCTFail("Expected emoji return edit")
            return
        }
        XCTAssertEqual(caret, 2)
        XCTAssertEqual(nextCaret, 3)
    }

    @MainActor
    func testAdjacentEmptyBreakResolvesOnOneSheetAndInterveningBlankDoesNotCoalesce() throws {
        func resolveBraces(text: String, blocks: [TextBlock]) -> ([UUID: CGFloat], [CGRect], CGFloat) {
            let storage = NSTextStorage()
            let lm = NSLayoutManager()
            storage.addLayoutManager(lm)
            let container = DocsSheetContainer(size: CGSize(width: 300, height: 10000))
            lm.addTextContainer(container)
            let body = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 500), textContainer: container)
            body.font = .systemFont(ofSize: 17)
            body.text = text
            body.textContainerInset = .zero
            container.size = CGSize(width: 300, height: 10000)
            lm.ensureLayout(for: container)
            let index = TextBlockIndex(text, saved: blocks)
            let stride = DocsPageBreakLayout.sheetStride(columnWidth: 300)
            let objects = blocks.indices.compactMap { row -> TextDocAnchoredObject? in
                guard blocks[row].content == .pageBreak else { return nil }
                return TextDocAnchoredObject(id: blocks[row].id, charIndex: index.starts[row],
                    height: TextBlockContent.pageBreak.previewHeight, gap: 8,
                    sheetStride: stride, isPageBreak: true)
            }
            var paths = [CGRect]()
            func line(_ charIndex: Int) -> (CGFloat, CGFloat) {
                let clamped = max(0, min(charIndex, storage.length - 1))
                let glyph = lm.glyphIndexForCharacter(at: clamped)
                let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let ink = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                return (fragment.minY, DocsPageBreakLayout.anchorBottom(ink: ink, fragment: fragment, inset: 0))
            }
            let tops = TextDocAnchoredObject.resolve(objects, width: 300, sheets: DocsSheetGeometry(width: 300),
                reserveBreak: { charIndex, bottom in container.reserveBreak(after: charIndex, through: bottom) },
                lineBottom: { line($0).1 }, lineTop: { line($0).0 },
                coalescesWithPreviousBreak: { DocsPageBreakLayout.isAdjacentEmptyBreak($0, in: index, text: text as NSString) },
                exclude: { rect in paths.append(rect); container.exclusionPaths.append(UIBezierPath(rect: rect)); lm.ensureLayout(for: container) })
            withExtendedLifetime(body) {}
            return (tops, paths, objects.first.flatMap { tops[$0.id] } ?? 0)
        }

        let adjacentBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(content: .pageBreak), TextBlock()]
        let adjacent = resolveBraces(text: "A\n\n\nB", blocks: adjacentBlocks)
        let firstAdjacentTop = try XCTUnwrap(adjacent.0[adjacentBlocks[1].id])
        let secondAdjacentTop = try XCTUnwrap(adjacent.0[adjacentBlocks[2].id])
        XCTAssertEqual(firstAdjacentTop, secondAdjacentTop, accuracy: 0.001)
        XCTAssertGreaterThan(firstAdjacentTop, 0)
        XCTAssertEqual(adjacent.1.count, 1)

        let separatedBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(), TextBlock(content: .pageBreak), TextBlock()]
        let separated = resolveBraces(text: "A\n\n\n\nB", blocks: separatedBlocks)
        let firstSeparatedTop = try XCTUnwrap(separated.0[separatedBlocks[1].id])
        let secondSeparatedTop = try XCTUnwrap(separated.0[separatedBlocks[3].id])
        XCTAssertGreaterThan(secondSeparatedTop, firstSeparatedTop)
        XCTAssertEqual(separated.1.count, 2)

        let breakIndex = TextBlockIndex("A\n\n\nB", saved: adjacentBlocks)
        let second = TextDocAnchoredObject(id: adjacentBlocks[2].id, charIndex: breakIndex.starts[2],
            height: 56, gap: 8, sheetStride: 810, isPageBreak: true)
        XCTAssertTrue(DocsPageBreakLayout.isAdjacentEmptyBreak(second, in: breakIndex, text: "A\n\n\nB" as NSString))
        let spacedIndex = TextBlockIndex("A\n \n\nB", saved: adjacentBlocks)
        let spaced = TextDocAnchoredObject(id: adjacentBlocks[2].id, charIndex: spacedIndex.starts[2],
            height: 56, gap: 8, sheetStride: 810, isPageBreak: true)
        XCTAssertFalse(DocsPageBreakLayout.isAdjacentEmptyBreak(spaced, in: spacedIndex, text: "A\n \n\nB" as NSString))
        let separateIndex = TextBlockIndex("A\n\n\n\nB", saved: separatedBlocks)
        let separatedBreak = TextDocAnchoredObject(id: separatedBlocks[3].id, charIndex: separateIndex.starts[3],
            height: 56, gap: 8, sheetStride: 810, isPageBreak: true)
        XCTAssertFalse(DocsPageBreakLayout.isAdjacentEmptyBreak(separatedBreak, in: separateIndex, text: "A\n\n\n\nB" as NSString))
        let fresh = DocsPageBreakLayout.resolvedHeight(top: 830, baseHeight: 72, sheetStride: 810, lineTop: 810)
        XCTAssertEqual(fresh, 72, accuracy: 0.001)
        let offOrigin = DocsPageBreakLayout.resolvedHeight(top: 850, baseHeight: 72, sheetStride: 810, lineTop: 830)
        XCTAssertEqual(offOrigin, 770, accuracy: 0.001)
    }

    func testSheetHeaderMetricsMatchPDFAndStayInsideFirstSheet() {
        let width = TextDocPageMetrics.textWidth
        let coverHeight = width / DocsPageLayout.coverAspect
        XCTAssertEqual(DocsSheetHeader.titlePointSize, 24)
        XCTAssertEqual(DocsSheetHeader.coverGap, 14)
        XCTAssertEqual(DocsSheetHeader.titleGap, 10)
        XCTAssertEqual(DocsSheetHeader.sectionSpacing, 6)
        XCTAssertEqual(DocsSheetHeader.bodyHeadroom, 6)
        let line = DocsSheetHeader.titleLineHeight()
        XCTAssertEqual(DocsSheetHeader.estimate(columnWidth: width, hasCover: true, hasTitle: true),
                       coverHeight + 14 + line + 10, accuracy: 0.001)
        XCTAssertEqual(DocsSheetHeader.bodyOffset(columnWidth: width, hasCover: true, hasTitle: true),
                       coverHeight + 14 + line + 10 + 6, accuracy: 0.001)
        XCTAssertEqual(DocsSheetHeader.estimate(columnWidth: width, hasCover: true, hasTitle: false),
                       coverHeight + 14, accuracy: 0.001)
        XCTAssertEqual(DocsSheetHeader.bodyOffset(columnWidth: width, hasCover: false, hasTitle: false), 6, accuracy: 0.001)
        XCTAssertEqual(DocsSheetHeader.estimate(columnWidth: width, hasCover: false, hasTitle: true),
                       line + 10, accuracy: 0.001)
        XCTAssertEqual(DocsSheetHeader.estimate(columnWidth: .nan, hasCover: true, hasTitle: false), 0)
        let page = DocsSheetGeometry(printHeight: 792, margin: 72)
        XCTAssertLessThan(DocsSheetHeader.bodyOffset(columnWidth: width, hasCover: true, hasTitle: true), page.content)
    }

    func testPDFPreviewSpreadAndBackgroundRules() {
        XCTAssertFalse(DocsPDFPreviewLayout.usesTwoPageSpread(CGSize(width: 319, height: 280)))
        XCTAssertFalse(DocsPDFPreviewLayout.usesTwoPageSpread(CGSize(width: 600, height: 700)))
        XCTAssertFalse(DocsPDFPreviewLayout.usesTwoPageSpread(CGSize(width: 800, height: 300)))
        XCTAssertTrue(DocsPDFPreviewLayout.usesTwoPageSpread(CGSize(width: 620, height: 360)))
        XCTAssertTrue(DocsPDFPreviewLayout.usesTwoPageSpread(CGSize(width: 706, height: 620)))
        var document = VeritasDocument(title: "Styled", layoutMode: .textDocument, richBodyPlainText: "Body")
        XCTAssertFalse(DocsPDFPreviewLayout.initialPageColors(document: document))
        var style = TextPageStyle()
        style.documentColorHex = "#FFF8EE"
        document.textPageStyle = style
        XCTAssertTrue(DocsPDFPreviewLayout.initialPageColors(document: document))
        style = TextPageStyle()
        style.backdropKind = .gradient
        style.backdropPrimaryHex = "#112233"
        style.backdropSecondaryHex = "#445566"
        document.textPageStyle = style
        XCTAssertTrue(DocsPDFPreviewLayout.initialPageColors(document: document))
        var options = DocsExportOptions()
        options.usePageColors = true
        XCTAssertTrue(DocsPDFPreviewLayout.usesBackdrop(document: document, options: options))
        options.usePageColors = false
        XCTAssertFalse(DocsPDFPreviewLayout.usesBackdrop(document: document, options: options))
        options.usePageColors = true
        options.useDarkAppearance = true
        XCTAssertFalse(DocsPDFPreviewLayout.usesBackdrop(document: document, options: options))
        options.useDarkAppearance = false
        style.backdropKind = TextPageStyle.BackdropKind.none
        document.textPageStyle = style
        XCTAssertFalse(DocsPDFPreviewLayout.usesBackdrop(document: document, options: options))
        document.textPageStyle = nil
        XCTAssertFalse(DocsPDFPreviewLayout.usesBackdrop(document: document, options: options))
    }
}
