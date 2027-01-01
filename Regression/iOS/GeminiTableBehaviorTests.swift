import XCTest
import DocumentModel
@testable import Veritas

final class GeminiTableBehaviorTests: XCTestCase {
    func testD01InspectorCanMoveRejectsEmptyAndBoundaryAxesAndPluralizesCells() {
        XCTAssertFalse(DocsTableInspector.canMove(indices: [], count: 4, backward: true))
        XCTAssertFalse(DocsTableInspector.canMove(indices: [], count: 4, backward: false))
        XCTAssertFalse(DocsTableInspector.canMove(indices: [0, 3], count: 4, backward: true))
        XCTAssertFalse(DocsTableInspector.canMove(indices: [0, 3], count: 4, backward: false))
        XCTAssertTrue(DocsTableInspector.canMove(indices: [1, 2], count: 4, backward: true))
        XCTAssertTrue(DocsTableInspector.canMove(indices: [1, 2], count: 4, backward: false))
        XCTAssertFalse(DocsTableInspector.canMove(indices: [0], count: 1, backward: true))
        XCTAssertFalse(DocsTableInspector.canMove(indices: [0], count: 1, backward: false))

        XCTAssertEqual(DocsTableInspector.cellCountLabel(1), "1 cell")
        XCTAssertEqual(DocsTableInspector.cellCountLabel(2), "2 cells")
    }

    func testD01SparseMovePreservesOrderAndRejectsLockedOrSoleAxisDelete() throws {
        var table = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 500, height: 220),
            rows: 5,
            columns: 5,
            placement: .anchored,
            anchorCharIndex: 0
        )
        var a1 = table.cell(row: 0, col: 0)
        a1.text = "A1"
        table.updateCell(a1)
        var d4 = table.cell(row: 3, col: 3)
        d4.text = "D4"
        table.updateCell(d4)
        let sparse = VeritasTableCellRange(
            tableID: table.id,
            anchorRow: 0,
            anchorCol: 0,
            customCells: [VeritasTableCellCoord(row: 0, col: 0), VeritasTableCellCoord(row: 3, col: 3)]
        )

        let moved = try XCTUnwrap(DocsTableEdit.run(.move(backward: false), rows: true, table: table, range: sparse))
        XCTAssertEqual(moved.selection.customCells, [VeritasTableCellCoord(row: 1, col: 0), VeritasTableCellCoord(row: 4, col: 3)])
        XCTAssertEqual(moved.table.cell(row: 1, col: 0).text, "A1")
        XCTAssertEqual(moved.table.cell(row: 4, col: 3).text, "D4")

        var locked = table
        locked.isLocked = true
        XCTAssertNil(DocsTableEdit.run(.move(backward: false), rows: true, table: locked, range: sparse))
        XCTAssertNil(DocsTableEdit.run(.delete, rows: true, table: table, range: .axis(table)))
    }

    func testD02PaletteStateIsDeterministicAcrossMixedAutomaticAndTransparentBand() {
        let fallback = ColorRGBA(hex: "#09C7DF", alpha: 0.25)
        let customRed = ColorRGBA(hex: "#FF5259", alpha: 1)
        let customBlue = ColorRGBA(hex: "#459BFA", alpha: 1)

        let mixedAB = DocsTableFormat.paletteState(from: [nil, customRed], defaultColor: fallback)
        let mixedBA = DocsTableFormat.paletteState(from: [customRed, nil], defaultColor: fallback)
        XCTAssertEqual(mixedAB, mixedBA)
        XCTAssertTrue(mixedAB.isMixed)
        XCTAssertNil(mixedAB.uniform)
        XCTAssertEqual(mixedAB.pickerSeed, fallback)
        XCTAssertEqual(mixedAB.pickerSeed.a, 0.25, accuracy: 0.001)

        let mixedColors = DocsTableFormat.paletteState(from: [customRed, customBlue], defaultColor: fallback)
        XCTAssertTrue(mixedColors.isMixed)
        XCTAssertEqual(mixedColors.pickerSeed, fallback)

        let autoOnly = DocsTableFormat.paletteState(from: [nil], defaultColor: fallback)
        XCTAssertFalse(autoOnly.isMixed)
        XCTAssertNil(autoOnly.uniform)
        XCTAssertEqual(autoOnly.pickerSeed, fallback)

        let explicitOnly = DocsTableFormat.paletteState(from: [customRed], defaultColor: fallback)
        XCTAssertFalse(explicitOnly.isMixed)
        XCTAssertEqual(explicitOnly.uniform, customRed)
        XCTAssertEqual(explicitOnly.pickerSeed, customRed)

        // Code -> Serif / Default clears docsCode so mono never sticks.
        var table = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 320, height: 120),
            rows: 2,
            columns: 2,
            placement: .anchored,
            anchorCharIndex: 0
        )
        let sel = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 0)
        table.applyDocsTrait(\.docsCode, value: true, range: sel)
        XCTAssertEqual(table.cell(row: 0, col: 0).docsCode, true)
        table.applyDocsTrait(\.docsFont, value: DocsTableFace.serif.rawValue, range: sel)
        table.applyDocsTrait(\.docsCode, value: nil, range: sel)
        XCTAssertNil(table.cell(row: 0, col: 0).docsCode)
        XCTAssertEqual(table.cell(row: 0, col: 0).docsFont, DocsTableFace.serif.rawValue)
    }

    func testD02SamplePresentationHandlesPageJustifiedINRBlankAndUnsupportedFormula() {
        let blank = VeritasTableCell(row: 0, col: 0, text: "")
        let blankPres = DocsTableFormat.samplePresentation(for: blank, calculation: nil)
        XCTAssertEqual(blankPres.accessibilityValue, "A1, empty")
        XCTAssertFalse(blankPres.isPage)
        XCTAssertFalse(blankPres.isJustified)

        var page = VeritasTableCell(row: 0, col: 1, text: "")
        let pid = UUID()
        page.docsPageID = pid
        let pageWithoutLookup = DocsTableFormat.samplePresentation(for: page, calculation: nil)
        XCTAssertTrue(pageWithoutLookup.isPage)
        XCTAssertEqual(pageWithoutLookup.text, "Page")
        XCTAssertEqual(pageWithoutLookup.accessibilityValue, "B1, Page: Page")

        let pageWithLookup = DocsTableFormat.samplePresentation(for: page, calculation: nil, pageTitles: [pid: "Roadmap"])
        XCTAssertEqual(pageWithLookup.text, "Roadmap")
        XCTAssertEqual(pageWithLookup.accessibilityValue, "B1, Page: Roadmap")

        var justified = VeritasTableCell(row: 1, col: 0, text: "Line one\nLine two")
        justified.alignmentRaw = 3
        let justifiedPres = DocsTableFormat.samplePresentation(for: justified, calculation: nil)
        XCTAssertTrue(justifiedPres.isJustified)

        var table = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 320, height: 120),
            rows: 2,
            columns: 2,
            placement: .anchored,
            anchorCharIndex: 0
        )
        var amount = table.cell(row: 1, col: 1)
        amount.text = "12345678.9"
        amount.numberFormat = TableNumberFormat(.currency, places: 2, grouping: true, currencyCode: "INR")
        table.updateCell(amount)
        let inrFormat = TableNumberFormat(.currency, places: 2, grouping: true, currencyCode: "INR")
        let expectedINR = inrFormat.display(.number(12345678.9), locale: Locale(identifier: "en_IN"))
        let inrPres = DocsTableFormat.samplePresentation(
            for: table.cell(row: 1, col: 1),
            calculation: TableCalculation(table),
            locale: Locale(identifier: "en_IN")
        )
        XCTAssertEqual(inrPres.text, expectedINR)
        XCTAssertEqual(inrPres.accessibilityValue, "B2, \(expectedINR)")
        XCTAssertNotEqual(inrPres.text, "12345678.9")
        XCTAssertFalse(inrPres.isPage)
        XCTAssertFalse(inrPres.isJustified)

        var unsupported = VeritasTableCell(row: 2, col: 0, text: "")
        unsupported.importSpreadsheetFormula(
            "VLOOKUP(A1,B1:C2,2,FALSE)",
            worksheet: "Sheet1",
            worksheetRow: 2,
            localRows: [0: 0, 1: 1, 2: 2],
            columns: 2,
            cachedValue: "42"
        )
        XCTAssertTrue(unsupported.hasUnsupportedFormula)
        let unsupportedPres = DocsTableFormat.samplePresentation(for: unsupported, calculation: nil)
        XCTAssertEqual(unsupportedPres.text, "…")
        XCTAssertEqual(unsupportedPres.accessibilityValue, "A3, …, unsupported formula")
        XCTAssertFalse(unsupportedPres.isPage)
        XCTAssertFalse(unsupportedPres.isJustified)
    }

    func testD02PageTitleMapResolvesByIDAndHandlesDuplicatesWhitespaceMissingAndFormulaLikeTitles() {
        let updatedID = UUID()
        let decoyOldNameID = UUID()
        let dupA = UUID()
        let dupB = UUID()
        let blankID = UUID()
        let missingID = UUID()
        let formulaID = UUID()
        let numericID = UUID()

        let entries: [DocsCellPages.Entry] = [
            .init(id: updatedID, title: "First Revision", preview: "", inTable: true),
            .init(id: updatedID, title: "Updated Page", preview: "", inTable: true),
            .init(id: decoyOldNameID, title: "Old Snapshot", preview: "", inTable: true),
            .init(id: dupA, title: "Shared Title", preview: "", inTable: true),
            .init(id: dupB, title: "Shared Title", preview: "", inTable: true),
            .init(id: blankID, title: "   \n  ", preview: "", inTable: true),
            .init(id: formulaID, title: "=1+1", preview: "", inTable: true),
            .init(id: numericID, title: "12345", preview: "", inTable: true)
        ]
        let map = DocsTableFormat.pageTitleMap(from: entries)
        XCTAssertEqual(map[updatedID], "Updated Page")
        XCTAssertEqual(map[decoyOldNameID], "Old Snapshot")
        XCTAssertEqual(map[dupA], "Shared Title")
        XCTAssertEqual(map[dupB], "Shared Title")

        var renamed = VeritasTableCell(row: 0, col: 0, text: "Old Snapshot")
        renamed.docsPageID = updatedID
        let renamedPres = DocsTableFormat.samplePresentation(for: renamed, calculation: nil, pageTitles: map)
        XCTAssertEqual(renamedPres.text, "Updated Page")
        XCTAssertEqual(renamedPres.accessibilityValue, "A1, Page: Updated Page")

        var dupCell = VeritasTableCell(row: 0, col: 1, text: "Legacy A")
        dupCell.docsPageID = dupA
        XCTAssertEqual(DocsTableFormat.samplePresentation(for: dupCell, calculation: nil, pageTitles: map).text, "Shared Title")

        var blankWithLegacy = VeritasTableCell(row: 1, col: 0, text: "Legacy Fallback")
        blankWithLegacy.docsPageID = blankID
        XCTAssertEqual(DocsTableFormat.samplePresentation(for: blankWithLegacy, calculation: nil, pageTitles: map).text, "Legacy Fallback")

        var blankNoLegacy = VeritasTableCell(row: 1, col: 1, text: "   ")
        blankNoLegacy.docsPageID = blankID
        XCTAssertEqual(DocsTableFormat.samplePresentation(for: blankNoLegacy, calculation: nil, pageTitles: map).text, "Page")

        var missingWithLegacy = VeritasTableCell(row: 2, col: 0, text: "Archived Ref")
        missingWithLegacy.docsPageID = missingID
        XCTAssertEqual(DocsTableFormat.samplePresentation(for: missingWithLegacy, calculation: nil, pageTitles: map).text, "Archived Ref")

        var missingNoLegacy = VeritasTableCell(row: 2, col: 1, text: "")
        missingNoLegacy.docsPageID = missingID
        XCTAssertEqual(DocsTableFormat.samplePresentation(for: missingNoLegacy, calculation: nil, pageTitles: map).text, "Page")

        var table = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 320, height: 120),
            rows: 4,
            columns: 2,
            placement: .anchored,
            anchorCharIndex: 0
        )
        var formulaPage = table.cell(row: 3, col: 0)
        formulaPage.docsPageID = formulaID
        formulaPage.text = "=2+2"
        formulaPage.isFormula = true
        table.updateCell(formulaPage)
        var numericPage = table.cell(row: 3, col: 1)
        numericPage.docsPageID = numericID
        numericPage.numberFormat = TableNumberFormat(.currency, places: 2, grouping: true, currencyCode: "USD")
        table.updateCell(numericPage)
        let calc = TableCalculation(table)
        let formulaPres = DocsTableFormat.samplePresentation(for: table.cell(row: 3, col: 0), calculation: calc, pageTitles: map)
        XCTAssertTrue(formulaPres.isPage)
        XCTAssertEqual(formulaPres.text, "=1+1")
        let numericPres = DocsTableFormat.samplePresentation(for: table.cell(row: 3, col: 1), calculation: calc, pageTitles: map)
        XCTAssertTrue(numericPres.isPage)
        XCTAssertEqual(numericPres.text, "12345")
    }

    func testD03StripPendingConfirmationRejectsDriftLockedInvalidAndAllowsValidAction() throws {
        var table = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 360, height: 180),
            rows: 3,
            columns: 3,
            placement: .anchored,
            anchorCharIndex: 0
        )
        var a1 = table.cell(row: 0, col: 0)
        a1.text = "Alpha"
        a1.isBold = true
        table.updateCell(a1)
        var b2 = table.cell(row: 1, col: 1)
        b2.text = "Beta"
        table.updateCell(b2)
        let selA1 = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 0)
        let selB2 = VeritasTableCellRange(tableID: table.id, anchorRow: 1, anchorCol: 1)
        let sparse = VeritasTableCellRange(
            tableID: table.id,
            anchorRow: 0,
            anchorCol: 0,
            customCells: [VeritasTableCellCoord(row: 0, col: 0), VeritasTableCellCoord(row: 2, col: 2)]
        )

        // Valid match allows confirmation.
        XCTAssertTrue(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: table,
            liveSelection: selA1,
            isValid: true
        ))
        // Selection drift (A1 -> B2 or A1 -> sparse or A1 -> whole table) refuses without mutation.
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: table,
            liveSelection: selB2,
            isValid: true
        ))
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: table,
            liveSelection: sparse,
            isValid: true
        ))
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: table,
            liveSelection: nil,
            isValid: true
        ))
        // Table revision drift refuses without mutation.
        var revised = table
        var c3 = revised.cell(row: 2, col: 2)
        c3.text = "Changed"
        revised.updateCell(c3)
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: revised,
            liveSelection: selA1,
            isValid: true
        ))
        // Locked table or host valid == false (e.g. read-only / undo nonce / retired pane) refuses.
        var locked = table
        locked.isLocked = true
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: locked,
            expectedSelection: selA1,
            liveTable: locked,
            liveSelection: selA1,
            isValid: true
        ))
        XCTAssertFalse(DocsTableBar.acceptsPending(
            expectedTable: table,
            expectedSelection: selA1,
            liveTable: table,
            liveSelection: selA1,
            isValid: false
        ))

        // Distinct cell operations: Clear Contents preserves formatting; Clear Formatting preserves text;
        // sole-row delete refuses without mutation.
        var cleared = table
        VeritasTableRangeHelper.clearCells(in: &cleared, range: selA1)
        XCTAssertEqual(cleared.cell(row: 0, col: 0).text, "")
        XCTAssertTrue(cleared.cell(row: 0, col: 0).isBold)
        XCTAssertEqual(cleared.cell(row: 1, col: 1).text, "Beta")

        var unstyled = table
        unstyled.clearFormatting { selA1.contains(row: $0, col: $1) }
        XCTAssertEqual(unstyled.cell(row: 0, col: 0).text, "Alpha")
        XCTAssertFalse(unstyled.cell(row: 0, col: 0).isBold)

        let oneRow = VeritasTableObject(
            rect: RectD(x: 0, y: 0, width: 240, height: 60),
            rows: 1,
            columns: 2,
            placement: .anchored,
            anchorCharIndex: 0
        )
        let rowRange = VeritasTableCellRange(tableID: oneRow.id, anchorRow: 0, anchorCol: 0)
        XCTAssertNil(DocsTableEdit.run(.delete, rows: true, table: oneRow, range: rowRange))
        let moved = try XCTUnwrap(DocsTableEdit.run(.insert(before: false), rows: true, table: oneRow, range: rowRange))
        XCTAssertEqual(moved.table.rows, 2)
    }
}
