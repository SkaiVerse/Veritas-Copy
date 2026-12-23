import DocumentModel
import Foundation
import XCTest

final class TableFormulaTests: XCTestCase {
  private func grid(_ data: [[String]]) -> VeritasTableObject {
    var table = VeritasTableObject(rect: .zero, rows: data.count, columns: data[0].count)
    for i in table.cells.indices {
      let cell = table.cells[i]
      let s = data[cell.row][cell.col]
      table.cells[i].text = s
      table.cells[i].isFormula = s.hasPrefix("=") ? true : nil
    }
    return table
  }

  func testTrackerAndLegacyRoundTrip() throws {
    var table = grid([
      ["Pages", "Running"], ["12", "=A2"], ["18", "=A3+B2"], ["30", "=A4+B3"],
      ["=SUM(ABOVE)", "=AVERAGE(A2:A4)"],
    ])
    let first = TableCalculation(table)
    XCTAssertEqual(first.value(at: TableAddress(4, 0)), .number(60))
    XCTAssertEqual(first.value(at: TableAddress(4, 1)), .number(20))
    table.cells[4].text = "24"
    let next = TableCalculation(table, previous: first)
    XCTAssertEqual((1...3).map { next.value(at: TableAddress($0, 1)).display }, ["12", "36", "66"])
    XCTAssertEqual(next.value(at: TableAddress(4, 0)), .number(66))
    XCTAssertEqual(next.value(at: TableAddress(4, 1)), .number(22))
    table.clearFormatting { _, _ in true }
    let restored = try JSONDecoder().decode(
      VeritasTableObject.self, from: JSONEncoder().encode(table))
    XCTAssertEqual(table, restored)
    XCTAssertEqual(TableCalculation(restored).value(at: TableAddress(4, 0)), .number(66))
    let legacy = try JSONDecoder().decode(
      VeritasTableCell.self, from: Data(#"{"text":"=A1"}"#.utf8))
    XCTAssertNil(legacy.isFormula)
    table.updateCell(legacy)
    XCTAssertEqual(TableCalculation(table).value(at: TableAddress(0, 0)), .text("=A1"))
  }

  func testLanguage() {
    let samples = [
      "2+3*4^2": "50", "-2^2": "-4", "2^3^2": "512", "(1+2)*2": "6",
      "SUM(1,2,3)": "6", "product(2,3)": "6", "COUNT(1,\"2kg\")": "1",
      "COUNTA(\"\",TRUE)": "1", "MIN(2,-1)": "-1", "MAX(-4,-1)": "-1",
      "MEDIAN(2,3,4,1)": "2.5", "MODE(2,2,1,1)": "1", "INT(-1.2)": "-2",
      "ABS(-4)": "4", "SIGN(-0.2)": "-1", "ROUND(AVERAGE(1,2,4),2)": "2.33",
      "ROUND(PI(),3)": "3.142", "ROUND(E()*LN2()*LOG2E(),2)": "2.72",
      "ROUND(LN10()*LOG10E()*SQRT1_2()*SQRT2(),4)": "1",
      "TRUE<>FALSE": "TRUE", "2>=1": "TRUE", "\"cost \"&3": "cost 3",
      "1/0": "#DIV/0!", "A100": "#REF!", "FAKE(1)": "#NAME?", "SUM(": "#SYNTAX!",
      "1+\"book\"": "#VALUE!", "2^99999": "#NUM!", String(repeating: "(", count: 50): "#LIMIT!",
    ]
    for (input, expected) in samples {
      let table = grid([["=" + input]])
      XCTAssertEqual(TableCalculation(table).display(table.cells[0]), expected, input)
    }
  }

  func testDirectionsAndErrorsRecover() {
    var table = grid([
      ["", "1", "=B1+1"], ["2", "=SUM(LEFT,RIGHT,ABOVE,BELOW)", "3"], ["", "4", ""],
    ])
    let first = TableCalculation(table)
    XCTAssertEqual(first.value(at: TableAddress(1, 1)), .number(10))
    XCTAssertEqual(first.references(at: TableAddress(1, 1)).count, 4)
    table.cells[1].text = "=C1"
    table.cells[1].isFormula = true
    let cycle = TableCalculation(table, previous: first)
    XCTAssertEqual(cycle.value(at: TableAddress(1, 1)), .error(.cycle))
    table.cells[1].text = "=2"
    let fixed = TableCalculation(table, previous: cycle)
    XCTAssertEqual(fixed.value(at: TableAddress(1, 1)), .number(11))
    XCTAssertEqual(fixed.value(at: TableAddress(0, 2)), .number(3))
  }

  func testDeepChainAndBoundedRange() {
    var table = grid([["1"]] + (1...1000).map { ["=A\($0)+1"] })
    XCTAssertEqual(TableCalculation(table).value(at: TableAddress(1000, 0)), .number(1001))
    table.rows = 100_000
    table.cells[1].text = "=SUM(A3:A100000)"
    XCTAssertEqual(TableCalculation(table).value(at: TableAddress(1, 0)), .error(.limit))
    XCTAssertEqual(TableAddress(9, 26).name, "AA10")
  }

  func testDraftIsolationAndStaleEdits() {
    let table = grid([["12", ""], ["18", ""]])
    var doc = VeritasDocument(tables: [table])
    let draft = TableFormulaDraft(documentID: doc.id, table: table, cell: table.cells[1])
    let edited = draft.editedCell("=A1")
    XCTAssertEqual(edited.id, table.cells[1].id)
    XCTAssertEqual(edited.isFormula, true)
    XCTAssertNil(draft.editedCell("ordinary").isFormula)
    XCTAssertTrue(draft.matches(doc))
    XCTAssertEqual(doc.tables[0], table)
    XCTAssertFalse(draft.matches(VeritasDocument(tables: [table])))
    doc.tables[0].isLocked = true
    XCTAssertFalse(draft.matches(doc))
    doc.tables[0].isLocked = false
    doc.tables[0].moveRow(from: 0, to: 1)
    XCTAssertFalse(draft.matches(doc))
  }
}

extension TableFormulaTests {
  func testStructuralReferencesAndDeletion() {
    var t = grid([["2", "=A1*2"], ["8", "=A2*2"], ["3", "=A3*2"], ["", "=SUM(A1:A2)"]])
    let originalID = t.cells[1].id
    t.sortRows(byColumn: 1, ascending: true, keepingFirstRow: false)
    XCTAssertEqual(t.cell(row: 0, col: 1).id, originalID)
    XCTAssertEqual(t.cell(row: 1, col: 1).text, "=A2*2")
    // All rows participate, including the total. The two original operands now occupy rows 1 and 4.
    XCTAssertEqual(t.cell(row: 2, col: 1).text, "=SUM(A1:A1,A4:A4)")
    let sorted = TableCalculation(t)
    XCTAssertEqual(
      (0..<4).map { sorted.value(at: TableAddress($0, 1)) },
      [.number(4), .number(6), .number(10), .number(16)])
    XCTAssertEqual(t.summary(fromRow: 3, column: 1, toward: .above).sum, 20)
    t.moveColumn(from: 0, to: 1)
    XCTAssertEqual(t.cell(row: 1, col: 0).text, "=B2*2")
    t.moveRow(from: 0, to: 2)
    XCTAssertEqual(t.cell(row: 2, col: 0).id, originalID)
    XCTAssertEqual(t.cell(row: 2, col: 0).text, "=B3*2")
    t.removeColumn(at: 1)
    XCTAssertEqual(TableCalculation(t).value(at: TableAddress(2, 0)), .error(.reference))
  }

  func testRangeGrowthShrinkAndDirectionalRecalculation() {
    var t = grid([["2", "=SUM(A1:A2)"], ["8", "=SUM(LEFT)"], ["=SUM(ABOVE)", "=A2"]])
    t.insertRow(at: 1)
    XCTAssertEqual(t.cell(row: 0, col: 1).text, "=SUM(A1:A3)")
    var cell = t.cell(row: 1, col: 0)
    cell.text = "5"
    t.updateCell(cell)
    XCTAssertEqual(TableCalculation(t).value(at: TableAddress(0, 1)), .number(15))
    t.removeRow(at: 0)
    XCTAssertEqual(TableCalculation(t).value(at: TableAddress(2, 0)), .number(13))
    t.insertColumn(at: 0)
    XCTAssertEqual(t.cell(row: 2, col: 2).text, "=B2")
    t.removeRow(at: 1)
    XCTAssertEqual(t.cell(row: 1, col: 2).text, "=#REF!")
    XCTAssertEqual(t.cell(row: 1, col: 1).text, "=SUM(ABOVE)")
    var shrink = grid([["1", "=SUM(A1:A3)"], ["2", ""], ["3", ""]])
    shrink.removeRow(at: 2)
    XCTAssertEqual(shrink.cells[1].text, "=SUM(A1:A2)")
  }

  func testCopyOffsetsAndPreservesDestinationIdentity() {
    var t = grid([["2", "=SUM(A1:A1)+LN2()&\"A1\""], ["8", ""], ["3", ""]])
    let copied = TableCellCopy([t.cells[1]], origin: TableAddress(0, 1))
    let target = t.cells[3].id
    XCTAssertTrue(copied.paste(into: &t, at: TableAddress(1, 1)))
    XCTAssertEqual(t.cells[3].text, "=SUM(A2:A2)+LN2()&\"A1\"")
    XCTAssertEqual(t.cells[3].id, target)
    XCTAssertTrue(copied.paste(into: &t, at: TableAddress(2, 0)))
    XCTAssertEqual(TableCalculation(t).value(at: TableAddress(2, 0)), .error(.reference))
    t.isLocked = true
    let locked = t
    XCTAssertFalse(copied.paste(into: &t, at: TableAddress(2, 1)))
    t.removeRow(at: 1)
    t.insertColumn(at: 0)
    XCTAssertEqual(t, locked)
  }
}

extension TableFormulaTests {
  func testDocumentRoundTripAllLayouts() throws {
    var t = grid([["12", "=A1/3"], ["", "=B1*3"]])
    t.textWrapMode = .wrapSquare
    t.rotation = 0.25
    t.anchorCharIndex = 3
    t.placement = .anchored
    for mode in CanvasLayoutMode.allCases {
      let doc = VeritasDocument(layoutMode: mode, tables: [t])
      let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(doc))
      XCTAssertEqual(restored.tables, [t])
      XCTAssertEqual(
        TableCalculation(restored.tables[0]).value(at: TableAddress(1, 1)), .number(12))
    }
  }

  func testChangedDependenciesAndQuotedSource() {
    var t = grid([["1", "2", "=A1", "=C1+1"], ["", "", "=1/3", "=C2*3"]])
    var old = TableCalculation(t)
    XCTAssertEqual(old.value(at: TableAddress(1, 3)).display, "1")
    for (index, text) in [(2, "=B1"), (0, "4"), (1, "9"), (2, "=A1"), (0, "8")] {
      t.cells[index].text = text
      let warm = TableCalculation(t, previous: old)
      let cold = TableCalculation(t)
      for cell in t.cells { XCTAssertEqual(warm.display(cell), cold.display(cell)) }
      old = warm
    }
    t.cells[2].text = "=\"A1\"&A1&\"B1\""
    t.cells[4].text = "=C1"
    t.moveColumn(from: 0, to: 3)
    XCTAssertEqual(t.cells[2].text, "=\"A1\"&D1&\"B1\"")
    XCTAssertEqual(t.cells[4].text, "=C1")
    XCTAssertNil(t.cells[4].isFormula)
  }
}
