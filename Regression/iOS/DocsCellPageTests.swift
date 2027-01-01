import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsCellPageTests: XCTestCase {
    @MainActor
    func testRecordIndicatorIgnoresTitleAndWhitespace() {
        var record = CollectionRecord(pageText: "  ")
        XCTAssertFalse(DocsCollectionTable.hasPageContent(record))
        record.pageText = "Body"
        XCTAssertTrue(DocsCollectionTable.hasPageContent(record))
    }

    @MainActor
    func testFormattedRowWithoutPagesDoesNotPastePartiallyAtTheEdge() throws {
        let owner = UUID()
        var grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 480, height: 112),
                                      rows: 2, columns: 3)
        grid.cells[0].text = "10"
        grid.cells[0].isBold = true
        grid.cells[0].numberFormat = TableNumberFormat(.currency, places: 2, grouping: true, currencyCode: "INR")
        let row = VeritasTableCellRange.axis(grid, row: 0)
        let edge = VeritasTableCellRange(tableID: grid.id, anchorRow: 1, anchorCol: 1)
        let room = VeritasTableCellRange(tableID: grid.id, anchorRow: 1, anchorCol: 0)
        for cut in [false, true] {
            DocsPageClipboard.copy(grid, range: row, owner: owner, cut: cut)
            let payload = try XCTUnwrap(DocsPageClipboard.current(owner))
            XCTAssertNil(payload.completeTargets(in: grid, at: edge))
            XCTAssertEqual(payload.completeTargets(in: grid, at: room)?.count, 0)
            XCTAssertNil(DocsPageClipboard.current(UUID()))
            XCTAssertEqual(DocsPageClipboard.current(owner)?.move, cut)
            var pasted = grid
            VeritasTableRangeHelper.pasteClipboard(into: &pasted, startingAt: room)
            let cell = pasted.cell(row: 1, col: 0)
            XCTAssertTrue(cell.isBold)
            XCTAssertEqual(cell.numberFormat, grid.cells[0].numberFormat)
            XCTAssertEqual(cell.id, grid.cell(row: 1, col: 0).id)
            XCTAssertEqual(cell.text, "10")
        }
    }

    func testInlineCellTitleValidatesTheOriginalTableAndSelection() throws {
        let table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 112),
                                       rows: 2, columns: 2)
        var document = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Parent")
        document.tables = [table]
        let request = DocsCellTitleRequest(owner: document.id, revision: 2, table: table,
                                           cell: table.cell(row: 1, col: 0))
        let slot = VeritasTableCellRange(tableID: table.id, anchorRow: 1, anchorCol: 0)
        let named = try request.candidate(" =1+1 ", document: document, revision: 2, selection: slot)
        XCTAssertEqual(named.text, "=1+1")
        XCTAssertNotEqual(named.isFormula, true)
        XCTAssertEqual(named.id, request.cell.id)
        XCTAssertEqual(try request.candidate("", document: document, revision: 2, selection: slot).text, "Page Title")
        XCTAssertThrowsError(try request.candidate("Two\nlines", document: document, revision: 2, selection: slot))
        XCTAssertThrowsError(try request.candidate("Test", document: document, revision: 3, selection: slot))
        XCTAssertThrowsError(try request.candidate("Test", document: document, revision: 2, selection: .axis(table)))
        XCTAssertEqual(document.tables[0], table)
        document.tables[0].isLocked = true
        XCTAssertThrowsError(try request.candidate("Test", document: document, revision: 2, selection: slot))
    }

    @MainActor
    func testNewCellPageCanInstallWithoutTargetingItsHiddenBody() throws {
        let (note, page) = try fixture("")
        let body = try DocsInsertionBody(note, focus: nil, caret: 0, dark: false, width: 320)
        let route = DocsPageRoute()
        XCTAssertEqual(DocsPageFlow(body.index, route: route).visible, [0])
        XCTAssertNotNil(body.index.location(of: page))
        XCTAssertNil(route.current)
        XCTAssertEqual(note.tables[0].cell(row: 0, col: 0).docsPageID, page)
    }

    @MainActor
    func testMixedCutRequiresFullFootprintAndLiveReturnOwner() throws {
        let (doc, _) = try fixture()
        var grid = doc.tables[0]
        let source = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0, extentCol: 1)
        let edge = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 2)
        for pageColumn in [0, 1] {
            grid.cells[pageColumn].docsPageID = UUID()
            grid.cells[1 - pageColumn].docsPageID = nil
            grid.cells[1 - pageColumn].text = "=A1"
            DocsPageClipboard.copy(grid, range: source, owner: doc.id, cut: true)
            let cut = try XCTUnwrap(DocsPageClipboard.current(doc.id))
            XCTAssertNil(cut.completeTargets(in: grid, at: edge))
            XCTAssertTrue(DocsPageClipboard.current(doc.id)?.move == true)
            XCTAssertEqual(cut.completeTargets(in: grid, at: source)?.count, 1)
            DocsPageClipboard.consumed(cut)
            XCTAssertFalse(try XCTUnwrap(DocsPageClipboard.current(doc.id)).move)
        }
        let field = UITextField()
        XCTAssertFalse(DocsFormulaSession.acceptsReturn(field, owner: field, retired: false))
        XCTAssertFalse(DocsFormulaSession.acceptsReturn(field, owner: nil, retired: true))
    }

    @MainActor
    private func fixture(_ title: String = "Budget\nApril") throws -> (VeritasDocument, UUID) {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Parent")
        note.textBlocks = [TextBlock()]
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 100), rows: 2, columns: 3)
        table.placement = .anchored
        table.anchorCharIndex = 0
        var cell = table.cells[0]
        cell.text = title
        table.updateCell(cell)
        note.tables = [table]
        var edit = DocsCellPageEdit(note: note, rich: NSAttributedString(string: "Parent"))
        let target = try edit.create(from: cell)
        cell.docsPageID = target.page
        edit.note.tables[0].updateCell(cell)
        return (try edit.finish(), target.page)
    }

    @MainActor
    func testPageProjectionBackAndRecoveryAfterLastCellDisappears() throws {
        var (note, page) = try fixture()
        let body = try DocsInsertionBody(note, focus: page, caret: 0, dark: false, width: 320)
        var route = DocsPageRoute()
        XCTAssertEqual(DocsPageFlow(body.index, route: route).visible, [0])
        route.reveal(page, in: body.index, enter: true)
        XCTAssertEqual(DocsPageFlow(body.index, route: route).visible, [1, 2])
        let grid = note.tables[0]
        XCTAssertGreaterThanOrEqual(DocsGridLayout(grid, rect: grid.rect, available: 320).rowHeight(0), 58)
        let origin = DocsCellOrigin(table: grid.id, cell: grid.cells[0].id, path: [])
        note.tables[0].moveColumn(from: 0, to: 2)
        let selection = try XCTUnwrap(origin.selection(in: note, page: page))
        XCTAssertEqual(selection.anchorCol, 2)
        VeritasTableRangeHelper.clearCells(in: &note.tables[0], range: selection)
        XCTAssertNil(origin.selection(in: note, page: page))
        XCTAssertNil(note.tables[0].cell(row: 0, col: 2).docsPageID)
        note.tables.removeAll()
        let archive = try PDFAndExportManager.exportVeritasArchive(document: note)
        let restored = try PDFAndExportManager.importVeritasArchive(from: archive).document
        XCTAssertEqual(DocsCellPages(restored)[page]?.flattened, "Budget — April")
        XCTAssertEqual(DocsCellPages(restored)[page]?.inTable, true)
    }

    @MainActor
    func testIndependentCopyRemapsDescendantsAndPreservesExternalLinks() throws {
        let (note, page) = try fixture()
        let body = try DocsInsertionBody(note, focus: page, caret: 0, dark: false, width: 320)
        let rich = NSMutableAttributedString(attributedString: body.rich)
        let start = body.index.starts[2]
        let internalURL = TextBlockAddress(noteID: note.id, blockID: page).url
        let external = try XCTUnwrap(URL(string: "https://example.org"))
        rich.addAttribute(.link, value: internalURL, range: NSRange(location: start, length: 2))
        rich.addAttribute(.link, value: external, range: NSRange(location: start + 2, length: 2))
        var edit = DocsCellPageEdit(note: note, rich: rich)
        let copy = try edit.clone(page)
        let index = TextBlockIndex(edit.rich.string, saved: edit.note.textBlocks)
        XCTAssertNotEqual(copy, page)
        XCTAssertEqual(index.blocks.count, 5)
        guard index.blocks.count == 5 else { return }
        XCTAssertNotEqual(index.blocks[2].id, index.blocks[4].id)
        let target = index.starts[4]
        XCTAssertEqual(edit.rich.attribute(.link, at: target, effectiveRange: nil) as? URL,
                       TextBlockAddress(noteID: note.id, blockID: copy).url)
        XCTAssertEqual(edit.rich.attribute(.link, at: target + 2, effectiveRange: nil) as? URL, external)
        edit.note.tables[0].cells[1].docsPageID = copy
        edit.note.tables[0].cells[2].docsPageID = page
        let revised = NSMutableAttributedString(attributedString: edit.rich)
        revised.replaceCharacters(in: NSRange(location: index.starts[3], length: 6), with: "Travel")
        revised.replaceCharacters(in: NSRange(location: target, length: 5), with: "June")
        edit.rich = revised
        let saved = try edit.finish()
        XCTAssertEqual(saved.tables[0].cells.prefix(3).map(\.text), ["Budget", "Travel", "Budget"])
        XCTAssertEqual(DocsCellPages(saved)[copy]?.preview, "June")
        XCTAssertEqual(DocsCellPages(saved)[page]?.preview, "April")
        let archive = try PDFAndExportManager.exportVeritasArchive(document: saved)
        let restored = try PDFAndExportManager.importVeritasArchive(from: archive).document
        XCTAssertEqual(restored.tables[0].cells.prefix(3).compactMap(\.docsPageID), [page, copy, page])
        XCTAssertEqual(DocsCellPages(restored)[copy]?.title, "Travel")
    }

    @MainActor
    func testAuditPageMoveRequiresEntireDestination() throws {
        let (doc, _) = try fixture()
        var grid = doc.tables[0]
        grid.cells[1].docsPageID = UUID()
        let payload = DocsPageClipboard.Payload(owner: doc.id, generation: 1, origin: TableAddress(0, 0),
                                                cells: Array(grid.cells.prefix(2)), move: true)
        let last = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 2)
        let room = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 1)
        XCTAssertNil(payload.completeTargets(in: grid, at: last))
        XCTAssertEqual(payload.completeTargets(in: grid, at: room)?.count, 2)
        XCTAssertTrue(payload.move)
    }

    @MainActor
    func testClipboardMoveOnceAndOverwriteGuard() throws {
        let (note, page) = try fixture()
        let grid = note.tables[0]
        let a = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0)
        let b = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 1)
        DocsPageClipboard.copy(grid, range: a, owner: note.id, cut: true)
        let transfer = try XCTUnwrap(DocsPageClipboard.current(note.id))
        XCTAssertTrue(transfer.move)
        XCTAssertFalse(transfer.canMove(in: [grid]), "Undo restored the source. Paste must clone.")
        var cleared = grid
        VeritasTableRangeHelper.clearCells(in: &cleared, range: a)
        XCTAssertTrue(transfer.canMove(in: [cleared]))
        XCTAssertFalse(transfer.canMove(in: []))
        XCTAssertNil(DocsPageClipboard.current(UUID()))
        var pasted = grid
        VeritasTableRangeHelper.pasteClipboard(into: &pasted, startingAt: b)
        XCTAssertNil(pasted.cells[1].docsPageID)
        XCTAssertEqual(pasted.cells[1].text, "Budget")
        let targets = transfer.targets(in: grid, at: b)
        XCTAssertEqual(targets[TableAddress(0, 1)], page)
        XCTAssertFalse(DocsCellPages.replacesContent(grid, with: pasted, pages: targets))
        XCTAssertTrue(DocsCellPages.replacesContent(grid, with: grid, pages: transfer.targets(in: grid, at: a)))
        DocsPageClipboard.consumed(transfer)
        XCTAssertEqual(DocsPageClipboard.current(note.id)?.move, false)
        UIPasteboard.general.string = "=2+3"
        XCTAssertNil(DocsPageClipboard.current(note.id))
        VeritasTableRangeHelper.pasteClipboard(into: &pasted, startingAt: a)
        XCTAssertNil(pasted.cells[0].docsPageID)
        XCTAssertNotEqual(pasted.cells[0].isFormula, true)
        XCTAssertTrue(DocsCellPages.replacesContent(grid, with: pasted, pages: [:]))
    }

    @MainActor
    func testBlankCreationExportsAndFormulaProtection() throws {
        let (blank, page) = try fixture("")
        XCTAssertEqual(DocsCellPages(blank)[page]?.title, "Page Title")
        _ = try DocsInsertionBody(blank, focus: page, caret: 0, dark: true, width: 320)
        let (note, _) = try fixture()
        let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: note))
        XCTAssertTrue(String(decoding: md, as: UTF8.self).contains("Budget — April"))
        let data = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: note))
        let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        XCTAssertTrue(rich.string.contains("Budget — April"))
        var edit = DocsCellPageEdit(note: note, rich: NSAttributedString(string: note.richBodyPlainText))
        var formula = note.tables[0].cells[1]
        formula.text = "=1+1"
        formula.isFormula = true
        XCTAssertThrowsError(try edit.create(from: formula))
        XCTAssertThrowsError(try edit.clone(UUID()))
        XCTAssertEqual(edit.note.textBlocks, note.textBlocks)
    }
}
