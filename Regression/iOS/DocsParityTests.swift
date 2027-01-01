import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsParityTests: XCTestCase {
    func testDynamicTitleScalingMatchesCraftCharacterTiers() {
        let shortTitle = "Quarterly Plan"
        let mediumTitle = String(repeating: "a", count: 65)
        let longTitle = String(repeating: "b", count: 120)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: false), 40)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: false), 30)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: false), 24)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: true), 32)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: true), 26)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: true), 21)
    }

    func testDynamicTitleWeightStepsDownForLongTitles() {
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: "Short"), .bold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "x", count: 60)), .semibold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "y", count: 110)), .medium)
    }

    func testDynamicTitleBoundaryValuesStayMonotonic() {
        let at50 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 50), compact: false)
        let at51 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 51), compact: false)
        let at100 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 100), compact: false)
        let at101 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 101), compact: false)
        XCTAssertGreaterThan(at50, at51)
        XCTAssertEqual(at51, at100)
        XCTAssertGreaterThan(at100, at101)
    }

    func testMarginBoundImageDraftLocksHorizontalOffsetAndPreservesClassic() {
        let noteID = UUID()
        let img = VeritasImageObject(
            assetFilename: "photo.png",
            rect: RectD(x: 42, y: 100, width: 300, height: 200)
        )
        var modern = DocsImageDraft(note: noteID, image: img, resize: false, startY: 100, marginBound: true)
        modern.update(CGSize(width: 120, height: 60), width: 600)
        XCTAssertEqual(modern.rect.x, 0)
        XCTAssertEqual(modern.rect.y, 160)

        var modernResize = DocsImageDraft(note: noteID, image: img, resize: true, startY: 100, marginBound: true)
        modernResize.update(CGSize(width: 80, height: 0), width: 600)
        XCTAssertEqual(modernResize.rect.x, 0)
        XCTAssertEqual(modernResize.rect.width, 380)

        var classic = DocsImageDraft(note: noteID, image: img, resize: false, startY: 100, marginBound: false)
        classic.update(CGSize(width: 120, height: 60), width: 600)
        XCTAssertEqual(classic.rect.x, 162)
        XCTAssertEqual(classic.rect.y, 160)
    }

    func testDocsMediaFlowOrderInterleavesByBlockAndTimestamp() {
        let b0 = UUID()
        let b1 = UUID()
        let t0 = Date(timeIntervalSince1970: 100)
        let t1 = Date(timeIntervalSince1970: 200)
        let t2 = Date(timeIntervalSince1970: 300)
        let link = DocsRichLinkCard(urlString: "https://example.com", blockID: b0, addedAt: t0)
        let file = DocsFileAttachment(assetFilename: "a.pdf", displayName: "A.pdf", fileExtension: "pdf", byteCount: 10, addedAt: t1, blockID: b1)
        let sketch = DocsSketchObject(title: "S", drawingFilename: "s.pkdrawing", createdAt: t2, blockID: b0)
        let unanchored = DocsFileAttachment(assetFilename: "u.pdf", displayName: "U.pdf", fileExtension: "pdf", byteCount: 10, addedAt: t0, blockID: nil)

        let ordered = DocsMediaFlowOrder.sorted(
            files: [file, unanchored],
            links: [link],
            sketches: [sketch],
            blockOrder: [b0: 0, b1: 1]
        )
        XCTAssertEqual(ordered.map(\.id), [
            "link-\(link.id.uuidString)",
            "sketch-\(sketch.id.uuidString)",
            "file-\(file.id.uuidString)",
            "file-\(unanchored.id.uuidString)"
        ])
    }

    func testInspectorIndexesSketchesAndReportsFindTruncation() {
        let repeated = Array(repeating: "needle", count: 251).joined(separator: " ")
        var doc = VeritasDocument(title: "Big", layoutMode: .textDocument, richBodyPlainText: repeated)
        let sketch = DocsSketchObject(title: "Architecture Sketch", drawingFilename: "s.pkdrawing")
        doc.docsSketches = [sketch]

        let attachments = DocsInspectorProjection.attachments(document: doc, snapshot: nil)
        XCTAssertTrue(attachments.contains { $0.kind == .sketch && $0.objectID == sketch.id && $0.title == "Architecture Sketch" })

        let limited = DocsInspectorProjection.findWithLimit(query: "needle", document: doc, snapshot: nil, attachments: attachments, limit: 250)
        XCTAssertEqual(limited.hits.count, 250)
        XCTAssertTrue(limited.isTruncated)

        let expanded = DocsInspectorProjection.findWithLimit(query: "needle", document: doc, snapshot: nil, attachments: attachments, limit: 500)
        XCTAssertEqual(expanded.hits.count, 251)
        XCTAssertFalse(expanded.isTruncated)
    }

    func testImageMarkupCanonicalCanvasDimensionsRoundTrip() throws {
        var img = VeritasImageObject(assetFilename: "p.png", rect: RectD(x: 0, y: 0, width: 320, height: 240))
        img.markupFilename = "m.pkdrawing"
        img.markupCanvasWidth = 640
        img.markupCanvasHeight = 480
        let data = try JSONEncoder().encode(img)
        let decoded = try JSONDecoder().decode(VeritasImageObject.self, from: data)
        XCTAssertEqual(decoded.markupCanvasWidth, 640)
        XCTAssertEqual(decoded.markupCanvasHeight, 480)
    }

    func testViewReferenceInspectorReportMarksUnreadableNotesIncomplete() {
        let complete = DocsViewReferenceInspector.Report(placements: 2, notes: 1, unreadableNotes: 0)
        XCTAssertFalse(complete.isIncomplete)
        let incomplete = DocsViewReferenceInspector.Report(placements: 2, notes: 1, unreadableNotes: 1)
        XCTAssertTrue(incomplete.isIncomplete)
    }

    // 8P.2 / P11 / R03: Active-page, child-page, folded-section, and orphan isolation.
    func testDocsMediaProjectionIsolatesPagesFoldsAndOrphans() {
        let text = "Root\nToggle\nInsideFold\nPageA\nBodyA\nPageA1\nBodyA1\nPageB\nBodyB"
        var blocks = [
            TextBlock(kind: .paragraph, depth: 0),
            TextBlock(kind: .section, depth: 0),
            TextBlock(kind: .paragraph, depth: 1),
            TextBlock(kind: .page, depth: 0),
            TextBlock(kind: .paragraph, depth: 1),
            TextBlock(kind: .page, depth: 1),
            TextBlock(kind: .paragraph, depth: 2),
            TextBlock(kind: .page, depth: 0),
            TextBlock(kind: .paragraph, depth: 1),
        ]
        let index = TextBlockIndex(text, saved: blocks)
        blocks = index.blocks
        let rootRow = blocks[0].id
        let toggleID = blocks[1].id
        let insideFold = blocks[2].id
        let pageA = blocks[3].id
        let bodyA = blocks[4].id
        let pageA1 = blocks[5].id
        let bodyA1 = blocks[6].id
        let pageB = blocks[7].id
        let bodyB = blocks[8].id

        let skRoot = DocsSketchObject(title: "Root", drawingFilename: "r.pkdrawing", blockID: rootRow)
        let skFold = DocsSketchObject(title: "Fold", drawingFilename: "f.pkdrawing", blockID: insideFold)
        let skA = DocsSketchObject(title: "A", drawingFilename: "a.pkdrawing", blockID: bodyA)
        let skA1 = DocsSketchObject(title: "A1", drawingFilename: "a1.pkdrawing", blockID: bodyA1)
        let fileB = DocsFileAttachment(assetFilename: "b.pdf", displayName: "B.pdf", fileExtension: "pdf", byteCount: 10, blockID: bodyB)
        let linkOrphan = DocsRichLinkCard(urlString: "https://example.com", blockID: nil)
        let skDangling = DocsSketchObject(title: "Dangling", drawingFilename: "d.pkdrawing", blockID: UUID())

        // Root with Toggle folded: sees Root owned only + both orphans ONCE.
        let rootRoute = DocsPageRoute(path: [], folded: [toggleID])
        let rootFlow = DocsPageFlow(index, route: rootRoute, enabled: true)
        let rootProj = DocsMediaFlowOrder.project(
            files: [fileB], links: [linkOrphan], sketches: [skRoot, skFold, skA, skA1, skDangling],
            index: index, flow: rootFlow, isRoot: true
        )
        XCTAssertEqual(rootProj.owned.map(\.id), ["sketch-\(skRoot.id.uuidString)"])
        XCTAssertEqual(Set(rootProj.unassigned.map(\.id)), Set([
            "link-\(linkOrphan.id.uuidString)",
            "sketch-\(skDangling.id.uuidString)"
        ]))

        // Root with Toggle unfolded: reveals skFold, still hides child/grandchild/sibling media.
        let unfoldedFlow = DocsPageFlow(index, route: DocsPageRoute(path: [], folded: []), enabled: true)
        let unfoldedProj = DocsMediaFlowOrder.project(
            files: [fileB], links: [linkOrphan], sketches: [skRoot, skFold, skA, skA1, skDangling],
            index: index, flow: unfoldedFlow, isRoot: true
        )
        XCTAssertEqual(unfoldedProj.owned.map(\.id), ["sketch-\(skRoot.id.uuidString)", "sketch-\(skFold.id.uuidString)"])

        // Inside Page A: sees skA ONLY (no Root, no Fold, no A1, no B, no orphans).
        let routeA = DocsPageRoute(path: [pageA], folded: [])
        let flowA = DocsPageFlow(index, route: routeA, enabled: true)
        let projA = DocsMediaFlowOrder.project(
            files: [fileB], links: [linkOrphan], sketches: [skRoot, skFold, skA, skA1, skDangling],
            index: index, flow: flowA, isRoot: false
        )
        XCTAssertEqual(projA.owned.map(\.id), ["sketch-\(skA.id.uuidString)"])
        XCTAssertTrue(projA.unassigned.isEmpty)

        // Inside Grandchild A1: sees skA1 ONLY.
        let routeA1 = DocsPageRoute(path: [pageA, pageA1], folded: [])
        let flowA1 = DocsPageFlow(index, route: routeA1, enabled: true)
        let projA1 = DocsMediaFlowOrder.project(
            files: [fileB], links: [linkOrphan], sketches: [skRoot, skFold, skA, skA1, skDangling],
            index: index, flow: flowA1, isRoot: false
        )
        XCTAssertEqual(projA1.owned.map(\.id), ["sketch-\(skA1.id.uuidString)"])
        XCTAssertTrue(projA1.unassigned.isEmpty)

        // Inside Sibling B: sees fileB ONLY.
        let routeB = DocsPageRoute(path: [pageB], folded: [])
        let flowB = DocsPageFlow(index, route: routeB, enabled: true)
        let projB = DocsMediaFlowOrder.project(
            files: [fileB], links: [linkOrphan], sketches: [skRoot, skFold, skA, skA1, skDangling],
            index: index, flow: flowB, isRoot: false
        )
        XCTAssertEqual(projB.owned.map(\.id), ["file-\(fileB.id.uuidString)"])
        XCTAssertTrue(projB.unassigned.isEmpty)
    }

    // 8P.2 / P07 / R03: Moving a lone sketch updates blockID only, preserving timestamp and drawing filename.
    func testLoneSketchMovePreservesTimestampAndFilename() {
        let index = TextBlockIndex("A\nB\nC")
        let bA = index.blocks[0].id
        let bC = index.blocks[2].id
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        var sketch = DocsSketchObject(title: "Lone", drawingFilename: "abc123.pkdrawing", createdAt: created, blockID: bA)
        let before = DocsMediaFlowOrder.project(files: [], links: [], sketches: [sketch], index: index, flow: DocsPageFlow(), isRoot: true)
        XCTAssertEqual(before.owned.first?.blockID, bA)
        sketch.blockID = bC
        let after = DocsMediaFlowOrder.project(files: [], links: [], sketches: [sketch], index: index, flow: DocsPageFlow(), isRoot: true)
        XCTAssertEqual(after.owned.first?.blockID, bC)
        XCTAssertEqual(sketch.createdAt, created)
        XCTAssertEqual(sketch.drawingFilename, "abc123.pkdrawing")
    }

    // 8P.3 / P01 / R04: Inactive paragraph B may be swiped while paragraph A has focus.
    func testPerBlockSwipeAllowsInactiveParagraphWhileEditingAnother() {
        XCTAssertTrue(DocsBlockSession.maySwipeBlock(
            start: 120, width: 320, velocity: CGPoint(x: -100, y: 10),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: true, touchedRow: 1, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 320, velocity: CGPoint(x: -100, y: 10),
            selected: NSRange(location: 0, length: 0), marked: false,
            bodyFocused: true, touchedRow: 0, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 320, velocity: CGPoint(x: -100, y: 10),
            selected: NSRange(location: 0, length: 2), marked: false,
            bodyFocused: true, touchedRow: 1, caretRow: 0, enabled: true
        ))
        XCTAssertFalse(DocsBlockSession.maySwipeBlock(
            start: 120, width: 320, velocity: CGPoint(x: -100, y: 10),
            selected: NSRange(location: 0, length: 0), marked: true,
            bodyFocused: true, touchedRow: 1, caretRow: 0, enabled: true
        ))
    }

    // R3 (owner correction IMG_0714.jpg / RPReplay_Final1798305381_still.jpeg):
    // Select Block handle sits INSIDE the trailing edge of the active row (replacing the
    // obsolete negative-X left-gutter placement). Preserves and strengthens clipping, zoom,
    // sidebar width, narrow-pane omission, and usable hit-target invariants.
    func testSelectBlockGutterHandleNeverClipsAcrossZoomAndSidebar() {
        for zoom in [CGFloat(0.5), 1.0, 2.0] {
            for sidebar in [CGFloat(0), 276] {
                let pane: CGFloat = 1024
                let column: CGFloat = 380
                if let placement = DocsBlockGutterLayout.selectBlockHandle(
                    paneWidth: pane, columnWidth: column, zoom: zoom, sidebarInset: sidebar
                ) {
                    let usablePane = max(0, pane - sidebar)
                    let visibleWidth = min(column, usablePane / zoom)
                    let left = placement.centerX - placement.width * 0.5
                    let right = placement.centerX + placement.width * 0.5
                    // Must sit strictly inside the trailing half of the row (never in left gutter).
                    XCTAssertGreaterThanOrEqual(left, -0.001)
                    XCTAssertGreaterThan(placement.centerX, visibleWidth * 0.5)
                    XCTAssertLessThanOrEqual(right, visibleWidth + 0.001)
                    XCTAssertLessThanOrEqual(right, column + 0.001)
                    // Maintain 44 pt on-screen touch target whenever column width permits.
                    XCTAssertEqual(placement.width * zoom, 44, accuracy: 0.01)
                    XCTAssertEqual(placement.height * zoom, 44, accuracy: 0.01)
                } else {
                    XCTFail("Expected trailing in-row handle for pane=\(pane) sidebar=\(sidebar) zoom=\(zoom)")
                }
            }
        }
        // Extremely narrow visible pane (< 120 pt on-screen) omits inline handle so accessible fallback applies.
        XCTAssertNil(DocsBlockGutterLayout.selectBlockHandle(paneWidth: 380, columnWidth: 460, zoom: 1.0, sidebarInset: 276))
        // Non-finite or non-positive zoom fails closed.
        XCTAssertNil(DocsBlockGutterLayout.selectBlockHandle(paneWidth: 1024, columnWidth: 380, zoom: 0, sidebarInset: 0))
    }

    // 8P.4 / R06: Inline Docs Collections hug short row counts instead of reserving 420 pt empty void.
    func testDocsCollectionSizingFitsStarterWithoutExcessWhitespaceAndRespectsCaps() {
        let h0 = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 0)
        let h1 = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 1)
        let h3 = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3)
        let h5 = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 5)
        let h30 = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 30)

        // The empty-state message needs 56 pt. A regular row reserves 42 pt plus its divider.
        XCTAssertEqual(h0, 202)
        XCTAssertEqual(h1, 189)
        XCTAssertGreaterThanOrEqual(h0, DocsCollectionSizing.minimumCardHeight)
        XCTAssertLessThan(h3, 300) // Starter 3-row table = 275 pt instead of 420 pt
        XCTAssertEqual(h3, 275)
        XCTAssertEqual(h3 - h1, 86)
        let accessible = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3, accessibilitySize: true)
        XCTAssertEqual(accessible, 317)
        XCTAssertGreaterThan(h5, h3)
        XCTAssertEqual(h30, 420)

        // Search bar adds 40 pt up to the cap; Kanban uses max lane count.
        let h3Search = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3, isSearching: true)
        XCTAssertEqual(h3Search, h3 + DocsCollectionSizing.searchBarHeight)
        let kanbanStarter = DocsCollectionSizing.height(for: .large, layout: .kanban, rowCount: 1)
        XCTAssertEqual(kanbanStarter, 254)

        // Caps remain intact across placement sizes and classic mode.
        XCTAssertEqual(DocsCollectionSizing.height(for: .compact, layout: .table, rowCount: 20), 196)
        XCTAssertEqual(DocsCollectionSizing.height(for: .standard, layout: .table, rowCount: 20), 312)
        XCTAssertEqual(DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3, classic: true), CGFloat(CollectionPlacement.Size.large.height))
    }

    // 8P.6 / P13: Docs cell slash registry (C01-C13), /ins=5, non-hijack boundaries & edge disabling.
    func testDocsCellSlashFiltersInsProtectsFormulasAndEnforcesEdges() {
        let ins = DocsCellSlashState.filtered(query: "/ins", row: 1, col: 1, rows: 3, columns: 3)
        XCTAssertEqual(ins.map(\.command.code), ["C01", "C02", "C03", "C04", "C05"])
        XCTAssertTrue(ins.allSatisfy(\.isEnabled))

        // Never hijacks formulas, fractions, dates, URLs, paths, double slash or marked text.
        for literal in ["=A1/B1", "1/2", "12/25/2026", "https://example.com", "/tmp/test", "//", "a/b"] {
            let ns = literal as NSString
            XCTAssertNil(DocsCellSlashState.detect(ns, selection: NSRange(location: ns.length, length: 0)), literal)
        }
        XCTAssertNil(DocsCellSlashState.detect("/ins" as NSString, selection: NSRange(location: 4, length: 0), marked: true))
        XCTAssertNil(DocsCellSlashState.detect("/ins" as NSString, selection: NSRange(location: 4, length: 0), readOnly: true))
        let valid = DocsCellSlashState.detect("  /ins" as NSString, selection: NSRange(location: 6, length: 0))
        XCTAssertEqual(valid?.query, "ins")
        if let valid {
            XCTAssertEqual(DocsCellSlashState.strippedText("  /ins", state: valid), "  ")
        }

        // Edge disabling on a 1x1 table: moves & deletes disabled.
        let edgeItems = DocsCellSlashState.filtered(query: "", row: 0, col: 0, rows: 1, columns: 1)
        let disabledCodes = Set(edgeItems.filter { !$0.isEnabled }.map(\.command.code))
        XCTAssertEqual(disabledCodes, Set(["C06", "C07", "C08", "C09", "C10", "C11"]))

        // C12 clears content preserving style; C13 clears styling preserving text & formula.
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 240, height: 80), rows: 2, columns: 2)
        var c0 = table.cell(row: 0, col: 0)
        c0.text = "Hello"
        c0.isBold = true
        table.updateCell(c0)
        _ = DocsCellSlashState.apply(.clearStyling, to: &table, row: 0, col: 0)
        XCTAssertEqual(table.cell(row: 0, col: 0).text, "Hello")
        XCTAssertFalse(table.cell(row: 0, col: 0).isBold)

        c0 = table.cell(row: 0, col: 0)
        c0.isBold = true
        table.updateCell(c0)
        _ = DocsCellSlashState.apply(.clearContent, to: &table, row: 0, col: 0)
        XCTAssertEqual(table.cell(row: 0, col: 0).text, "")
        XCTAssertTrue(table.cell(row: 0, col: 0).isBold)
    }
}
