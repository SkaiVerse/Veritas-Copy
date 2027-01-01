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
}
