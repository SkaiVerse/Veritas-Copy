import Foundation

/// An immutable source snapshot. Geometry, style and viewport changes cannot invalidate it.
public struct TableCalculation: Sendable {
  private struct Input: Equatable, Sendable {
    let text: String
    let page: Bool
    let formula: Bool
    let unsupported: Bool
  }
  private let id: UUID
  private let rows: Int
  private let columns: Int
  private let headerRow: Bool
  private let headerColumn: Bool
  private var formatted = [TableAddress: String]()
  private var inputs = [TableAddress: Input]()
  private var results = [TableAddress: TableValue]()
  private var costs = [TableAddress: Int]()
  private var exhausted = false
  private var dependencies = [TableAddress: Set<TableAddress>]()

  public func value(at address: TableAddress) -> TableValue {
    if let input = inputs[address], input.page { return .pageTitle(input.text) }
    return results[address] ?? .text(inputs[address]?.text ?? "")
  }

  public func references(at address: TableAddress) -> Set<TableAddress> {
    dependencies[address] ?? []
  }

  public func display(_ cell: VeritasTableCell) -> String {
    display(at: TableAddress(cell.row, cell.col))
  }

  public func display(at address: TableAddress) -> String {
    formatted[address] ?? value(at: address).display
  }

  public init(_ table: VeritasTableObject, previous: TableCalculation? = nil, locale: Locale = .current) {
    id = table.id
    rows = table.rows
    columns = table.columns
    headerRow = table.hasHeaderRow
    headerColumn = table.hasHeaderColumn
    for cell in table.cells {
      let address = TableAddress(cell.row, cell.col)
      inputs[address] = Input(text: cell.text, page: cell.docsPageID != nil, formula: cell.isFormula == true, unsupported: cell.hasUnsupportedFormula)
    }
    if let old = previous, !old.exhausted, old.id == id, old.rows == rows, old.columns == columns,
       old.headerRow == headerRow, old.headerColumn == headerColumn {
      reuseUnaffected(old)
    }
    evaluate(table)
    for cell in table.cells {
      let a = TableAddress(cell.row, cell.col)
      if cell.hasUnsupportedFormula, let cached = cell.spreadsheetFormula?.cachedValue, !cached.isEmpty {
        formatted[a] = TableFormulaError.unsupported.rawValue + " (cached: " + cached + ")"
      } else if let format = cell.numberFormat {
        formatted[a] = format.display(value(at: a), locale: locale)
      }
    }
  }

  private mutating func evaluate(_ table: VeritasTableObject) {
    var programs = [TableAddress: [FormulaStep]]()
    var budget = 250_000
    for cell in table.cells where cell.isFormula == true && cell.docsPageID == nil {
      let origin = TableAddress(cell.row, cell.col)
      if cell.hasUnsupportedFormula {
        results[origin] = .error(.unsupported)
        continue
      }
      // Charge cached programs too so a warm grid cannot exceed the cold export budget.
      if results[origin] != nil {
        budget -= costs[origin] ?? 0
        if budget < 0 {
          self = TableCalculation(table)
          return
        }
        continue
      }
      let before = budget
      do {
        guard budget > 0 else { throw TableFormulaError.limit }
        var parser = try FormulaParser(cell.text)
        let steps = try parser.compile()
        budget -= steps.count
        var refs = Set<TableAddress>()
        for step in steps {
          let addresses = try expand(step, origin)
          budget -= addresses.count
          guard budget >= 0 else { throw TableFormulaError.limit }
          refs.formUnion(addresses)
        }
        dependencies[origin] = refs
        programs[origin] = steps
      } catch { results[origin] = .error(error as? TableFormulaError ?? .syntax) }
      costs[origin] = before - budget
      if budget <= 0 { exhausted = true }
    }
    // Iterative postorder traversal. Deep chains never recurse on the UI or worker stack.
    for root in programs.keys where results[root] == nil {
      var stack = [(root, false)]
      var active = Set<TableAddress>()
      while let (a, finish) = stack.popLast() {
        if finish { active.remove(a) }
        guard results[a] == nil, let steps = programs[a] else { continue }
        if finish {
          do { results[a] = try execute(steps, a) } catch {
            results[a] = .error(error as? TableFormulaError ?? .syntax)
          }
        } else if !active.insert(a).inserted {
          results[a] = .error(.cycle)
        } else {
          stack.append((a, true))
          for target in references(at: a) where programs[target] != nil && results[target] == nil {
            stack.append((target, false))
          }
        }
      }
    }
  }

  private mutating func reuseUnaffected(_ old: Self) {
    var dirty = Set(inputs.keys).union(old.inputs.keys).filter {
      inputs[$0] != old.inputs[$0] || old.results[$0] == .error(.limit)
    }
    var reverse = [TableAddress: [TableAddress]]()
    for (origin, refs) in old.dependencies {
      for ref in refs { reverse[ref, default: []].append(origin) }
    }
    var queue = Array(dirty)
    while let a = queue.popLast() {
      for dependent in reverse[a] ?? [] where dirty.insert(dependent).inserted {
        queue.append(dependent)
      }
    }
    for (address, result) in old.results where !dirty.contains(address) {
      results[address] = result
      costs[address] = old.costs[address]
      dependencies[address] = old.dependencies[address]
    }
  }

  private func expand(_ step: FormulaStep, _ origin: TableAddress) throws -> [TableAddress] {
    let r: Range<Int>
    let c: Range<Int>
    switch step {
    case .cell(let a):
      r = a.row..<(a.row + 1)
      c = a.col..<(a.col + 1)
    case .range(let a, let b):
      r = min(a.row, b.row)..<(max(a.row, b.row) + 1)
      c = min(a.col, b.col)..<(max(a.col, b.col) + 1)
    case .direction(let name):
      guard (0..<rows).contains(origin.row), (0..<columns).contains(origin.col) else {
        throw TableFormulaError.reference
      }
      switch name {
      case "ABOVE":
        r = min(headerRow ? 1 : 0, origin.row)..<origin.row
        c = origin.col..<(origin.col + 1)
      case "BELOW":
        r = (origin.row + 1)..<rows
        c = origin.col..<(origin.col + 1)
      case "LEFT":
        r = origin.row..<(origin.row + 1)
        c = min(headerColumn ? 1 : 0, origin.col)..<origin.col
      default:
        r = origin.row..<(origin.row + 1)
        c = (origin.col + 1)..<columns
      }
    default: return []
    }
    guard r.upperBound <= rows, c.upperBound <= columns else { throw TableFormulaError.reference }
    guard r.count <= 20_000 / max(1, c.count) else { throw TableFormulaError.limit }
    return r.flatMap { row in c.map { TableAddress(row, $0) } }
  }

  private func execute(_ steps: [FormulaStep], _ origin: TableAddress) throws -> TableValue {
    var stack = [[TableValue]]()
    func scalar() throws -> TableValue {
      guard let values = stack.popLast(), values.count == 1 else { throw TableFormulaError.value }
      return values[0]
    }
    for step in steps {
      switch step {
      case .literal(let value): stack.append([value])
      case .cell, .range, .direction:
        let values = try expand(step, origin).map { a -> TableValue in
          let v = value(at: a)
          if case .error(let e) = v { throw e }
          if case .text(let s) = v, s.utf8.count > 8192 { throw TableFormulaError.limit }
          if case .pageTitle(let s) = v, s.utf8.count > 8192 { throw TableFormulaError.limit }
          return v
        }
        stack.append(values)
      case .unary(let op):
        let x = try scalar().numberValue()
        stack.append([.number(op == "-" ? -x : x)])
      case .binary(let op):
        let b = try scalar()
        let a = try scalar()
        stack.append([try .binary(op, a, b)])
      case .call(let name, let count):
        let args = Array(stack.suffix(count))
        stack.removeLast(count)
        stack.append([try .call(name, args)])
      }
    }
    return try scalar()
  }
}
