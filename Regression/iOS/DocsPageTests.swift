import XCTest
import SwiftUI
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

final class DocsPageTests: XCTestCase {
    @MainActor
    func testNavigationTransitionOwnsOnlyTheDocumentViewportAndCancels() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 600))
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let pane = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 560))
        let peer = UIScrollView(frame: pane.frame.offsetBy(dx: 410, dy: 0))
        let body = UITextView(frame: pane.bounds)
        root.view.addSubview(pane)
        root.view.addSubview(peer)
        pane.addSubview(body)
        pane.semanticContentAttribute = .forceLeftToRight
        let parent = DocsPageRoute()
        var child = parent
        child.path = [UUID()]
        let key = DocsPageMotion.key
        func direction() throws -> CATransitionSubtype? {
            try XCTUnwrap(pane.layer.animation(forKey: key) as? CATransition).subtype
        }
        DocsPageMotion.apply(to: body, previous: parent, next: child, enabled: true)
        XCTAssertEqual(try direction(), .fromRight)
        XCTAssertNil(body.layer.animation(forKey: key))
        XCTAssertNil(peer.layer.animation(forKey: key))
        DocsPageMotion.apply(to: body, previous: child, next: parent, enabled: true)
        XCTAssertEqual(try direction(), .fromLeft)
        pane.semanticContentAttribute = .forceRightToLeft
        DocsPageMotion.apply(to: body, previous: child, next: parent, enabled: true)
        XCTAssertEqual(try direction(), .fromRight)
        DocsPageMotion.apply(to: body, previous: parent, next: child, enabled: false)
        XCTAssertNil(pane.layer.animation(forKey: key))
        var folded = parent
        folded.folded.insert(UUID())
        DocsPageMotion.apply(to: body, previous: parent, next: folded, enabled: true)
        XCTAssertNil(pane.layer.animation(forKey: key))
        let unrelated = CATransition()
        unrelated.type = .fade
        unrelated.duration = 1
        pane.layer.add(unrelated, forKey: key)
        DocsPageMotion.apply(to: body, previous: parent, next: child, enabled: false)
        XCTAssertEqual((pane.layer.animation(forKey: key) as? CATransition)?.type, .fade)
    }

    func testPageExcerptIncludesObjectsAndStopsBeforeSibling() {
        let text = "Weekly\nSample\nSentence\n\nToggle\nOne line\n\nInside\nNow" as NSString
        let rows = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(depth: 1), TextBlock(depth: 1),
                    TextBlock(kind: .section, depth: 1), TextBlock(depth: 2), TextBlock(depth: 1),
                    TextBlock(kind: .page, depth: 1), TextBlock()]
        let index = TextBlockIndex(text as String, saved: rows)
        let snippet = DocsPageExcerpt.make(page: 0, end: index.end(of: 0), index: index, text: text,
                                           labels: [3: ["Image"], 6: ["Table"], 8: ["Collection"]])
        XCTAssertEqual(snippet, "Sample · Sentence · Image · Toggle · One line · Table · Inside")
        XCTAssertEqual(DocsPageExcerpt.make(page: 7, end: 8, index: index, text: text, labels: [:]), "")
    }

    func testBackdropChoicesUseLocalSafeOrderedAssetsAndAllLegacyTones() {
        let files = ["z.png", "a.png", "../outside.jpg", "", "a.png", "nested/a.jpg",
                     "b.png", "c.png", "d.png", "e.png", "f.png"]
        XCTAssertEqual(DocsCardBackdrop.pagePhotos(files), ["z.png", "a.png", "b.png", "c.png", "d.png", "e.png"])
        XCTAssertEqual(DocsCardBackdrop.tones.count, 6)
        XCTAssertEqual(DocsCardBackdrop.labels.count, DocsCardBackdrop.tones.count)
    }

    func testBackdropRequestRejectsLateCancelledReplacedAndResetResults() {
        let request = UUID()
        XCTAssertTrue(DocsCardPhotoRequest.accepts(request, current: request, cancelled: false))
        XCTAssertFalse(DocsCardPhotoRequest.accepts(request, current: request, cancelled: true))
        XCTAssertFalse(DocsCardPhotoRequest.accepts(request, current: UUID(), cancelled: false))
        XCTAssertFalse(DocsCardPhotoRequest.accepts(request, current: nil, cancelled: false))
    }

    func testCardControlsShareScrollWhenShortNarrowOrAccessible() {
        let large = CGSize(width: 900, height: 600)
        XCTAssertTrue(DocsCardLayout.sideBySide(size: large, accessibility: false))
        XCTAssertFalse(DocsCardLayout.sideBySide(size: large, accessibility: true))
        XCTAssertFalse(DocsCardLayout.sideBySide(size: CGSize(width: 400, height: 650), accessibility: false))
        XCTAssertFalse(DocsCardLayout.sideBySide(size: CGSize(width: 900, height: 240), accessibility: false))
    }

    @MainActor
    func testEveryCardTreatmentFitsExistingFormatWithoutChangingPageIdentity() throws {
        XCTAssertEqual(TextPageCard.Preview.allCases.map(\.displayName),
                       ["Standard", "Emoji", "Book", "Sticky Note", "Gallery", "None"])
        let page = TextBlock(kind: .page)
        for shape in TextPageCard.Shape.allCases {
            for preview in TextPageCard.Preview.allCases {
                var card = TextPageCard()
                card.shape = shape
                card.preview = preview
                let bytes = try JSONEncoder().encode(card)
                XCTAssertEqual(try JSONDecoder().decode(TextPageCard.self, from: bytes), card)
                let size = CGSize(width: card.wide ? 450 : 190, height: card.rowHeight)
                let row = DocsPageRow(block: page, title: "Weekly", excerpt: "🌊 A long mixed text preview",
                                      rect: CGRect(origin: .zero, size: size), images: [])
                let view = DocsPageTile(row: row, card: card, directory: FileManager.default.temporaryDirectory)
                let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
                XCTAssertEqual(host.sizeThatFits(in: size), size)
                XCTAssertEqual(row.id, page.id)
            }
        }
    }

    func testGalleryUsesOneToThreeOverlappingFramesAndKeepsLegacyCounts() {
        for size in [CGSize(width: 150, height: 65), CGSize(width: 445, height: 122)] {
            for count in 1...3 {
                let frames = DocsCardGallery.frames(count: count, size: size)
                XCTAssertEqual(frames.count, count)
                for frame in frames {
                    XCTAssertTrue(frame.intersects(CGRect(origin: .zero, size: size)))
                }
                for (left, right) in zip(frames, frames.dropFirst()) {
                    XCTAssertLessThan(left.minX, right.minX)
                    XCTAssertTrue(left.intersects(right))
                }
            }
        }
        for legacy in 4...6 { XCTAssertEqual(DocsCardGallery.limit(legacy), legacy) }
        XCTAssertEqual(DocsCardGallery.limit(Int.max), 6)
        XCTAssertEqual(DocsCardGallery.limit(Int.min), 1)
    }

    func testCardPhotosUseLiveTextOrderThenPickerOrderIncludingDuplicateAssets() {
        let index = TextBlockIndex("Page\nPhotos\nTail")
        let ids = (0..<6).map { _ in UUID() }
        let objects = ids.map { TextDocAnchoredObject(id: $0, charIndex: 0, height: 50, gap: 8) }
        let files = [ids[0]: "z", ids[1]: "a", ids[2]: "z", ids[3]: "c", ids[4]: "b"]
        let offsets = [ids[0]: 6, ids[1]: 6, ids[2]: 6, ids[3]: 5, ids[4]: 12, ids[5]: 5]
        let photos = DocsCardPhotos.ordered(objects, files: files, offsets: offsets, index: index)
        XCTAssertEqual(photos.map { $0.1 }, ["c", "z", "a", "z", "b"])
        XCTAssertEqual(photos.map { $0.0 }, [1, 1, 1, 1, 2])
        var swapped = objects
        swapped.swapAt(0, 1)
        XCTAssertEqual(DocsCardPhotos.ordered(swapped, files: files, offsets: offsets, index: index).map { $0.1 },
                       ["c", "a", "z", "z", "b"])
    }

    func testCardEmojiEditingPreservesGraphemesAndLegacySlots() {
        let four = "🚀👩🏾‍💻🇦🇺🌊"
        XCTAssertEqual(four.count, 4)
        XCTAssertEqual(DocsCardEmoji.replacing(four, slot: 4, with: "🎯"), four)
        XCTAssertEqual(DocsCardEmoji.replacing(four, slot: 1, with: "🔥"), "🚀🔥🇦🇺🌊")
        XCTAssertEqual(DocsCardEmoji.replacing(four, slot: 1, with: nil), "🚀🇦🇺🌊")
        XCTAssertEqual(DocsCardEmoji.replacing(four + "🦉😀", slot: 5, with: "🎯"), four + "🦉🎯")
        XCTAssertEqual(DocsCardEmoji.replacing("", slot: 3, with: "🚀"), "🚀")
        XCTAssertTrue(DocsCardEmoji.choices("rocket").contains("🚀"))
        XCTAssertEqual(Set(DocsCardEmoji.catalogue).count, DocsCardEmoji.catalogue.count)
    }

    func testStructuredPageReservesFirstInputAfterItsSubtreeWithoutRenamingTitle() throws {
        let rows = [TextBlock(kind: .page), TextBlock(kind: .page, depth: 1),
                    TextBlock(depth: 2), TextBlock()]
        let text = "Weekly\nInside\nHidden 🌊\nNow" as NSString
        let index = TextBlockIndex(text as String, saved: rows)
        var route = DocsPageRoute()
        route.reveal(rows[0].id, in: index, enter: true)
        let flow = DocsPageFlow(index, route: route)
        XCTAssertNil(flow.entryOffset(in: index, page: rows[0].id))
        let photo = UUID(), table = UUID()
        let anchors = [photo: index.starts[2], table: index.starts[3]]
        let gap = try XCTUnwrap(DocsWritingBoundary.pageEnd(rows[0].id, in: index, text: text,
                                                            flow: flow, offsets: anchors))
        XCTAssertEqual(gap.selection.location, "Weekly".utf16.count)
        XCTAssertEqual(index.blocks, rows)
        let result = try gap.edit("A\nB", in: index, text: text, anchors: anchors)
        XCTAssertEqual(text.replacingCharacters(in: NSRange(location: gap.insertion, length: 0),
                                                with: result.replacement), "Weekly\nInside\nHidden 🌊\nA\nB\nNow")
        XCTAssertEqual(result.index.blocks.map(\.depth), [0, 1, 2, 1, 1, 0])
        XCTAssertEqual(result.index.blocks[3].id, gap.reserved.id)
        XCTAssertEqual(result.index.blocks.last?.id, rows[3].id)
        XCTAssertEqual(result.offsets[photo], anchors[photo])
        XCTAssertEqual(result.offsets[table], result.index.starts[5])
        XCTAssertEqual(result.caret, result.index.starts[4] + 1)
        XCTAssertThrowsError(try gap.edit("X", in: index, text: text, anchors: [:]))
        route.reveal(rows[1].id, in: index, enter: true)
        let child = DocsPageFlow(index, route: route)
        XCTAssertNil(DocsWritingBoundary.pageEnd(rows[1].id, in: index, text: text, flow: child, offsets: anchors))
        XCTAssertNil(DocsWritingBoundary.pageEnd(rows[0].id, in: index, text: text, flow: child, offsets: anchors))
    }

    func testFirstOpenLandsInVisibleChildWithoutCrossingIntoOtherPages() {
        let blocks = [TextBlock(kind: .page), TextBlock(kind: .page, depth: 1),
                      TextBlock(depth: 2), TextBlock(depth: 1), TextBlock()]
        let index = TextBlockIndex("Parent\nChild\n\nAfter\nOutside", saved: blocks)
        var route = DocsPageRoute()
        route.reveal(blocks[0].id, in: index, enter: true)
        let parent = DocsPageFlow(index, route: route)
        XCTAssertEqual(parent.entryOffset(in: index, page: blocks[0].id), index.starts[3])
        XCTAssertNil(parent.entryOffset(in: index, page: blocks[1].id))
        route.reveal(blocks[1].id, in: index, enter: true)
        let child = DocsPageFlow(index, route: route)
        XCTAssertEqual(child.entryOffset(in: index, page: blocks[1].id), index.starts[2])
        XCTAssertTrue(child.allows(NSRange(location: index.starts[2], length: 0), in: index))
        XCTAssertFalse(child.allows(NSRange(location: index.starts[3], length: 0), in: index))
    }
    @MainActor
    func testDraftIsolationAndOwnership() {
        var note = VeritasDocument(title: "Draft", layoutMode: .textDocument)
        let original = note
        var draft = DocsPageDraft(note)
        draft.style.wide = true
        draft.paper = .dark
        XCTAssertEqual(original, note)
        XCTAssertTrue(draft.accepts(note, reading: false))
        XCTAssertFalse(draft.accepts(note, reading: true))
        XCTAssertFalse(draft.accepts(VeritasDocument(layoutMode: .textDocument), reading: false))
        note.textPageStyle = draft.style
        XCTAssertFalse(draft.accepts(note, reading: false))
        note = original
        note.paperColor = .cream
        XCTAssertFalse(draft.accepts(note, reading: false))
        note = original
        note.layoutMode = .whiteboard
        XCTAssertFalse(draft.accepts(note, reading: false))
    }

    @MainActor
    func testCoverOnlyChangePreservesLegacySpacing() throws {
        let note = VeritasDocument(layoutMode: .textDocument)
        var draft = DocsPageDraft(note)
        XCTAssertEqual(draft.style, draft.initialStyle)
        draft.style.coverFilename = "header.jpg"
        XCTAssertFalse(draft.typographyChanged)
        let old = DocsPageLayout.body(nil, color: .black)
        let updated = DocsPageLayout.body(draft.style, color: .black)
        let before = try XCTUnwrap(old[.paragraphStyle] as? NSParagraphStyle)
        let after = try XCTUnwrap(updated[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertEqual(before.lineSpacing, after.lineSpacing)
        draft.style.spacing = .regular
        XCTAssertTrue(draft.typographyChanged)
    }

    @MainActor
    func testHighlightsFollowInkAcrossPaperChanges() {
        let text = NSMutableAttributedString(string: "ABC!", attributes: [.foregroundColor: UIColor.white])
        let all = NSRange(location: 0, length: text.length)
        for (index, shade) in DocsHighlight.allCases.enumerated() {
            text.addAttribute(.backgroundColor, value: shade.color(dark: false), range: NSRange(location: index, length: 1))
        }
        text.addAttribute(.backgroundColor, value: UIColor.purple, range: NSRange(location: 3, length: 1))
        for dark in [true, false] {
            text.addAttribute(.foregroundColor, value: dark ? UIColor.white : UIColor.black, range: all)
            DocsPageLayout.adaptHighlights(in: text, darkPaper: dark)
            for (index, shade) in DocsHighlight.allCases.enumerated() {
                XCTAssertEqual(text.attribute(.backgroundColor, at: index, effectiveRange: nil) as? UIColor,
                               shade.color(dark: dark))
            }
            XCTAssertEqual(text.attribute(.backgroundColor, at: 3, effectiveRange: nil) as? UIColor, UIColor.purple)
        }
    }

    @MainActor
    func testPageGeometryAndCrop() {
        XCTAssertEqual(DocsPageLayout.columnWidth(pane: 320, wide: false), 288)
        XCTAssertEqual(DocsPageLayout.columnWidth(pane: 1200, wide: false), 760)
        XCTAssertEqual(DocsPageLayout.columnWidth(pane: 1200, wide: true), 1080)
        let image = CGSize(width: 200, height: 300)
        let rect = CGRect(x: 48, y: 48, width: 400, height: 100)
        XCTAssertEqual(DocsPageLayout.crop(image, in: rect, position: 0).minY, rect.minY)
        XCTAssertEqual(DocsPageLayout.crop(image, in: rect, position: 1).maxY, rect.maxY)
        XCTAssertEqual(DocsPageLayout.crop(image, in: rect, position: 0.5).midY, rect.midY)
    }

    @MainActor
    func testTypeDefaultsSkipExplicitRunsAndLinks() throws {
        let body = NSMutableAttributedString(string: "Body\nTitle\nLink\nStyled 😀",
                                            attributes: DocsPageLayout.body(nil, color: .black))
        body.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 28), range: NSRange(location: 5, length: 5))
        body.addAttribute(.link, value: "https://example.com", range: NSRange(location: 11, length: 4))
        let custom = UIFont.italicSystemFont(ofSize: 17)
        body.addAttribute(.font, value: custom, range: NSRange(location: 16, length: 6))
        var style = TextPageStyle()
        style.face = .serif
        style.spacing = .relaxed
        let result = DocsPageLayout.restyle(body, from: nil, to: style)
        XCTAssertEqual(result.string, body.string)
        let p = try XCTUnwrap(result.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(p.lineSpacing, 7)
        XCTAssertEqual(result.attribute(.font, at: 0, effectiveRange: nil) as? UIFont,
                       DocsPageLayout.font(.serif, size: 15.5))
        for i in [5, 11, 16] {
            XCTAssertEqual(result.attributedSubstring(from: NSRange(location: i, length: 4)),
                           body.attributedSubstring(from: NSRange(location: i, length: 4)))
        }
    }

    @MainActor
    func testHighlightAndClearKeepLinksAndAttachments() {
        let defaults = DocsPageLayout.body(nil, color: .black)
        var run: [NSAttributedString.Key: Any] = [.link: "https://example.com", .underlineStyle: 1]
        DocsPageLayout.format(&run, clearing: false, highlight: DocsHighlight.mint.color(dark: true), defaults: defaults)
        XCTAssertNotNil(run[.backgroundColor])
        DocsPageLayout.format(&run, clearing: true, highlight: nil, defaults: defaults)
        XCTAssertNil(run[.backgroundColor])
        XCTAssertNotNil(run[.link])
        XCTAssertEqual(run[.underlineStyle] as? Int, 1)
        let attachment = NSTextAttachment()
        var divider: [NSAttributedString.Key: Any] = [.attachment: attachment]
        DocsPageLayout.format(&divider, clearing: true, highlight: nil, defaults: defaults)
        XCTAssertEqual(divider.count, 1)
        XCTAssertTrue(divider[.attachment] as? NSTextAttachment === attachment)
    }

    @MainActor
    func testVisibleAndHiddenTitleExportsAndCoverRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(title: "Summit", layoutMode: .textDocument, richBodyPlainText: "Valley")
        var style = TextPageStyle()
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 60)).pngData { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        }
        let name = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "png")
        style.coverFilename = name
        let directory = store.assetDirectory(for: note.id)
        for visible in [true, false] {
            style.showTitle = visible
            note.textPageStyle = style
            try store.saveDocument(note)
            XCTAssertTrue(PDFAndExportManager.referencedAssetNames(in: note).contains(name))
            _ = store.cleanUpUnusedAssets()
            XCTAssertNotNil(DocsPageLayout.cover(name, directory: directory))
            let pdf = try XCTUnwrap(PDFDocument(data: PDFAndExportManager.exportVectorPDF(document: note, assetDirectory: directory)))
            let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: note))
            let rtf = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: note))
            let rich = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil)
            for output in [try XCTUnwrap(pdf.string), String(decoding: md, as: UTF8.self), rich.string] {
                XCTAssertTrue(output.contains("Valley"))
                XCTAssertEqual(output.contains("Summit"), visible)
            }
        }
    }
}
