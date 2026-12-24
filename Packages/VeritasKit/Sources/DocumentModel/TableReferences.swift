import Foundation

/// An axis edit applies to all references in the same transaction as the cell permutation.
/// No row IDs need to be regenerated or persisted. The permutation follows cell identity.
enum TableAxisEdit {
  case insert(Int)
  case remove(Int)
  case reorder([Int])

  func intervals(_ original: ClosedRange<Int>) -> [ClosedRange<Int>] {
    let low = original.lowerBound
    let high = original.upperBound
    switch self {
    case .insert(let i):
      return [(low >= i ? low + 1 : low)...(high >= i ? high + 1 : high)]
    case .remove(let i):
      if low == high && low == i { return [] }
      return [(low > i ? low - 1 : low)...(high >= i ? high - 1 : high)]
    case .reorder(let positions):
      guard positions.indices.contains(high) else { return [original] }
      // A sort may scatter a rectangular aggregate. Preserve exactly its original members.
      var spans = [ClosedRange<Int>]()
      for position in positions[original].sorted() {
        if let last = spans.last, last.upperBound + 1 == position {
          spans[spans.count - 1] = last.lowerBound...position
        } else {
          spans.append(position...position)
        }
      }
      return spans
    }
  }
}

extension FormulaToken {
  static func rewrite(_ source: String, transform: (TableAddress, TableAddress?) -> String)
    -> String
  {
    guard let tokens = try? scan(source) else { return source }
    let original = Array(source)
    var text = ""
    var start = 0
    var i = 0
    while i < tokens.count {
      let first = tokens[i]
      i += 1
      guard let a = TableAddress(first.key), i == tokens.count || tokens[i].key != "(" else {
        continue
      }
      var b: TableAddress?
      if i + 1 < tokens.count, tokens[i].key == ":", let end = TableAddress(tokens[i + 1].key) {
        b = end
        i += 2
      }
      text += String(original[start..<first.span.lowerBound])
      start = tokens[i - 1].span.upperBound
      let mapped = transform(a, b)
      let canonical = a.name + (b.map { ":" + $0.name } ?? "")
      text += mapped == canonical ? String(original[first.span.lowerBound..<start]) : mapped
    }
    return text + String(original[start...])
  }
}

extension VeritasTableObject {
  mutating func remapFormulas(rows rowAxis: Bool, edit: TableAxisEdit) {
    for index in cells.indices where cells[index].isFormula == true && !cells[index].hasUnsupportedFormula {
      let source = cells[index].text
      cells[index].text = FormulaToken.rewrite(source) { a, end in
        let b = end ?? a
        let x = rowAxis ? a.row : a.col
        let y = rowAxis ? b.row : b.col
        guard max(x, y) < (rowAxis ? rows : columns) else {
          return a.name + (end.map { ":" + $0.name } ?? "")
        }
        let spans = edit.intervals(min(x, y)...max(x, y))
        guard !spans.isEmpty else { return "#REF!" }
        return spans.map { span in
          let lo = x <= y ? span.lowerBound : span.upperBound
          let hi = x <= y ? span.upperBound : span.lowerBound
          let first = rowAxis ? TableAddress(lo, a.col) : TableAddress(a.row, lo)
          let last = rowAxis ? TableAddress(hi, b.col) : TableAddress(b.row, hi)
          return end == nil ? first.name : first.name + ":" + last.name
        }.joined(separator: ",")
      }
    }
  }
}

/// A local copy keeps original coordinates, styling and source. External text has no intent flag.
public struct TableCellCopy: Sendable {
  private let cells: [VeritasTableCell]
  private let origin: TableAddress

  public init(_ cells: [VeritasTableCell], origin: TableAddress) {
    self.cells = cells
    self.origin = origin
  }

  @discardableResult
  public func paste(into table: inout VeritasTableObject, at destination: TableAddress) -> Bool {
    guard !table.isLocked, (0..<table.rows).contains(destination.row),
      (0..<table.columns).contains(destination.col),
      origin.row >= 0, origin.col >= 0
    else { return false }
    let dr = destination.row - origin.row
    let dc = destination.col - origin.col
    func shifted(_ a: TableAddress) -> TableAddress? {
      let (r, overR) = a.row.addingReportingOverflow(dr)
      let (c, overC) = a.col.addingReportingOverflow(dc)
      guard !overR, !overC, (0..<table.rows).contains(r), (0..<table.columns).contains(c) else {
        return nil
      }
      return TableAddress(r, c)
    }
    var changed = false
    for source in cells {
      guard let target = shifted(TableAddress(source.row, source.col)) else { continue }
      let original = table.cell(row: target.row, col: target.col)
      var copy = source
      copy.id = original.id
      copy.row = target.row
      copy.col = target.col
      if copy.isFormula == true && !copy.hasUnsupportedFormula {
        copy.text = FormulaToken.rewrite(source.text) { a, b in
          guard let first = shifted(a) else { return "#REF!" }
          guard let b else { return first.name }
          guard let last = shifted(b) else { return "#REF!" }
          return first.name + ":" + last.name
        }
      }
      if original != copy {
        table.updateCell(copy)
        changed = true
      }
    }
    return changed
  }
}
