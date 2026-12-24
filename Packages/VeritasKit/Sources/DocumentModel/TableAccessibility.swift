import Foundation

public extension VeritasTableObject {
    func accessibleCellLabel(_ cell: VeritasTableCell, calculation: TableCalculation?) -> String {
        var parts = [TableAddress(cell.row, cell.col).name,
                     "Row \(cell.row + 1) of \(rows)", "Column \(cell.col + 1) of \(columns)"]
        if isHeader(row: cell.row, col: cell.col) { parts.append("Header") }
        func addHeader(_ row: Int, _ col: Int) {
            let header = self.cell(row: row, col: col)
            let label = calculation?.display(header) ?? (header.isFormula == true ? "" : header.text)
            if !label.isEmpty { parts.append(label) }
        }
        if hasHeaderRow && cell.row > 0 { addHeader(0, cell.col) }
        if hasHeaderColumn && cell.col > 0 { addHeader(cell.row, 0) }
        if isLocked { parts.append("Locked") }
        return parts.joined(separator: ", ")
    }

    func accessibleCellValue(_ cell: VeritasTableCell, displayed: String) -> String {
        var parts = [String]()
        if cell.isFormula == true {
            parts.append("Formula")
            if let error = TableFormulaError(rawValue: displayed) {
                parts.append(error.explanation)
            } else if cell.hasUnsupportedFormula {
                parts.append("Unsupported spreadsheet formula")
            }
        }
        if let format = cell.numberFormat, format.kind == .currency { parts.append(format.currencyCode) }
        parts.append(displayed.isEmpty ? "Blank" : displayed)
        return parts.joined(separator: ", ")
    }
}
