import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsStylesR74Tests: XCTestCase {
    func testC01DockClampsAfterChangingFaceAndPane() {
        let placement = CGSize(width: 150, height: -220)
        let narrow = CGSize(width: 350, height: 450)
        XCTAssertEqual(DocsStyleScope.clamp(placement, panel: CGSize(width: 350, height: 405), pane: narrow),
                       CGSize(width: 0, height: -45))
        let large = CGSize(width: 850, height: 720)
        XCTAssertEqual(DocsStyleScope.clamp(placement, panel: CGSize(width: 428, height: 440), pane: large),
                       placement)
        XCTAssertEqual(DocsStyleScope.clamp(.zero, panel: CGSize(width: 428, height: 440), pane: large), .zero)
    }

    func testC01ToolWidthsAndDragLimitsStayLocalToPane() {
        XCTAssertEqual(DocsStyleScope.toolsWidth(pane: 800, symbols: 6, accessibility: false), 420)
        XCTAssertEqual(DocsStyleScope.toolsWidth(pane: 370, symbols: 6, accessibility: false), 330)
        XCTAssertGreaterThanOrEqual(DocsStyleScope.toolsWidth(pane: 238, symbols: 8, accessibility: false), 8 * 44)
        XCTAssertGreaterThan(DocsStyleScope.toolsWidth(pane: 370, symbols: 6, accessibility: true), 420)
        let offset = DocsStyleScope.clamp(CGSize(width: -700, height: -850),
                                          panel: CGSize(width: 400, height: 220), pane: CGSize(width: 650, height: 480))
        XCTAssertEqual(offset, CGSize(width: -125, height: -260))
    }

    func testR74TitleTiersUseGraphemeClustersIncludingEmoji() {
        let emoji50 = String(repeating: "🌟", count: 50)
        let emoji51 = emoji50 + "x"
        let emoji100 = String(repeating: "🌟", count: 100)
        let emoji101 = emoji100 + "x"

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: emoji50, compact: false), 40)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: emoji51, compact: false), 30)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: emoji100, compact: false), 30)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: emoji101, compact: false), 24)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: emoji50), .bold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: emoji51), .semibold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: emoji100), .semibold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: emoji101), .medium)
    }

    func testR74SavedStyleStripsPhotosRejectsDuplicatesAndCleansDefaultAndOverrides() throws {
        var doc = VeritasDocument(title: "Source", layoutMode: .textDocument)
        var style = TextPageStyle()
        style.face = .serif
        style.coverFilename = "secret-cover.jpg"
        style.coverDescription = "Private"
        style.coverPosition = 0.8
        style.backdropKind = .image
        style.backdropFilename = "secret-bg.jpg"
        doc.textPageStyle = style

        let draft = DocsPageDraft(doc)
        var saved = DocsSavedStyles()
        XCTAssertTrue(saved.name("Warm Serif", draft: draft, rename: nil))
        XCTAssertFalse(saved.name("warm serif", draft: draft, rename: nil))
        XCTAssertFalse(saved.name("   ", draft: draft, rename: nil))

        let item = try XCTUnwrap(saved.items.first)
        XCTAssertNil(item.style.coverFilename)
        XCTAssertEqual(item.style.coverDescription, "")
        XCTAssertEqual(item.style.coverPosition, 0.5)
        XCTAssertNil(item.style.backdropFilename)
        XCTAssertNil(item.style.backdropKind)

        // Applying onto a target doc preserves the target's existing cover photo.
        var target = VeritasDocument(title: "Target", layoutMode: .textDocument)
        var targetStyle = TextPageStyle()
        targetStyle.coverFilename = "keep-me.jpg"
        target.textPageStyle = targetStyle
        var targetDraft = DocsPageDraft(target)
        item.apply(to: &targetDraft)
        XCTAssertEqual(targetDraft.style.coverFilename, "keep-me.jpg")
        XCTAssertEqual(targetDraft.style.face, .serif)

        // Setting default & child override, then deleting clears both references cleanly.
        let childID = UUID()
        saved.defaultID = item.id
        saved.set(item.id, document: target.id, page: childID)
        XCTAssertEqual(saved.selected(document: target.id, path: [childID])?.id, item.id)
        saved.delete(item.id)
        XCTAssertNil(saved.defaultID)
        XCTAssertNil(saved.selected(document: target.id, path: [childID]))
    }

    func testR74TemplateInsertionRemapsInternalLinksAndPreservesNeighbors() throws {
        let pageBlock = TextBlock(kind: .page, depth: 0)
        let bodyBlock = TextBlock(depth: 1)
        let srcBody = "Template\nInside"
        var source = VeritasDocument(title: "Tmpl", layoutMode: .textDocument, richBodyPlainText: srcBody)
        source.textBlocks = [pageBlock, bodyBlock]
        let internalURL = TextBlockAddress(noteID: source.id, blockID: pageBlock.id).url
        let externalURL = try XCTUnwrap(URL(string: "https://example.org"))
        let srcRich = NSMutableAttributedString(string: srcBody)
        srcRich.addAttribute(.link, value: internalURL, range: NSRange(location: 0, length: 8))
        srcRich.addAttribute(.link, value: externalURL, range: NSRange(location: 9, length: 6))

        let dstBlock = TextBlock()
        let dstBody = "Existing"
        var dest = VeritasDocument(title: "Dest", layoutMode: .textDocument, richBodyPlainText: dstBody)
        dest.textBlocks = [dstBlock]
        let dstIndex = TextBlockIndex(dstBody, saved: dest.textBlocks)
        let dstRich = NSAttributedString(string: dstBody)

        let inserted = try TextBlockTemplate(
            source: source, body: srcRich,
            destination: dest, rich: dstRich, index: dstIndex,
            caret: dstBody.utf16.count,
            separator: NSAttributedString(string: "\n"),
            linkKey: .link
        )
        XCTAssertNotEqual(inserted.first, pageBlock.id)
        let ns = inserted.content.string as NSString
        let tmplRange = ns.range(of: "Template")
        let insideRange = ns.range(of: "Inside")
        XCTAssertEqual(inserted.content.attribute(.link, at: tmplRange.location, effectiveRange: nil) as? URL,
                       TextBlockAddress(noteID: dest.id, blockID: inserted.first).url)
        XCTAssertEqual(inserted.content.attribute(.link, at: insideRange.location, effectiveRange: nil) as? URL,
                       externalURL)
    }

    func testPhase4DraftCancelAndLegacyResetPreserveDocument() {
        var legacy = VeritasDocument(title: "Legacy", layoutMode: .textDocument)
        legacy.paperColor = .white
        var draft = DocsPageDraft(legacy)
        XCTAssertEqual(draft.style.spacing, .tight)
        XCTAssertFalse(draft.hasChanges)
        draft.style.face = .serif
        draft.style.spacing = .relaxed
        draft.paper = .dark
        draft.updateBody = true
        XCTAssertTrue(draft.hasChanges)
        XCTAssertFalse(draft.accepts(legacy, reading: true))
        XCTAssertTrue(draft.accepts(legacy, reading: false))
        draft.restoreInitial()
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.style.spacing, .tight)
        XCTAssertEqual(draft.paper, .white)
        draft.style.spacing = .relaxed
        draft.resetToOriginal()
        XCTAssertEqual(draft.style.spacing, .tight)
        XCTAssertEqual(draft.paper, .white)
    }
}
