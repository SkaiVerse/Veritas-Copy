import Foundation

/// Snapshot from the workbook. Only cell.text participates in live, local recalculation.
/// Never substitute the old cache into a dependent formula.
public struct TableSpreadsheetFormula: Codable, Hashable, Sendable {
    public let worksheet: String
    public let address: String
    public let source: String
    public let cachedValue: String?
    public let unsupportedReason: String?

    fileprivate static func translate(_ source: String, rows: [Int: Int], columns: Int) -> String? {
        guard var parser = try? FormulaParser(source), let steps = try? parser.compile() else { return nil }
        for step in steps {
            switch step {
            case .direction:
                // ABOVE and similar names have Veritas-specific meaning.
                return nil
            case .call(let name, let count):
                switch name {
                case "SUM", "PRODUCT", "AVERAGE", "COUNT", "COUNTA", "MIN", "MAX", "MEDIAN", "MODE":
                    guard count > 0 else { return nil }
                case "ABS", "INT", "SIGN": guard count == 1 else { return nil }
                case "ROUND": guard count == 2 else { return nil }
                case "PI": guard count == 0 else { return nil }
                default: return nil
                }
            default: break
            }
        }

        var local = true
        let expression = FormulaToken.rewrite(source) { start, end in
            let last = end ?? start
            guard start.col < columns, last.col < columns,
                  let firstRow = rows[start.row], let lastRow = rows[last.row],
                  // A repeated first row must never bridge missing rows on a later page.
                  lastRow - firstRow == last.row - start.row else {
                local = false
                return "#REF!"
            }
            let a = TableAddress(firstRow, start.col).name
            return end == nil ? a : a + ":" + TableAddress(lastRow, last.col).name
        }
        return local ? expression : nil
    }
}

public extension VeritasTableCell {
    var hasUnsupportedFormula: Bool {
        isFormula == true && spreadsheetFormula?.unsupportedReason != nil
    }

    /// Call only for explicit SpreadsheetML formula elements, never arbitrary pasted text.
    mutating func importSpreadsheetFormula(_ expression: String, worksheet: String, worksheetRow: Int,
                                           localRows: [Int: Int], columns: Int, cachedValue: String?,
                                           kind: String = "normal", sharedIndex: String? = nil) {
        let source = expression.hasPrefix("=") ? expression : "=" + expression
        let translated = kind == "normal"
            ? TableSpreadsheetFormula.translate(source, rows: localRows, columns: columns) : nil
        let reason: String?
        if kind != "normal" {
            let group = sharedIndex.map { " (group \($0))" } ?? ""
            reason = "Unsupported Excel formula type \(kind)\(group)"
        } else if translated == nil {
            reason = "Unsupported Excel expression or reference outside this table"
        } else {
            reason = nil
        }
        text = translated ?? source
        isFormula = true
        spreadsheetFormula = TableSpreadsheetFormula(
            worksheet: worksheet, address: TableAddress(worksheetRow, col).name, source: source,
            cachedValue: cachedValue, unsupportedReason: reason)
    }
}
