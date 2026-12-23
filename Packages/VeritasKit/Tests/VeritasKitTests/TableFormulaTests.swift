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
    let table = grid([["12",""],["18",""]])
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
