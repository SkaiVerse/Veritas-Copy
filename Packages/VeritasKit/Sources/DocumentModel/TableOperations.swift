import Foundation

public struct TableDimensions: Equatable, Sendable {
    public let rows: Int
    public let columns: Int

    public init?(rows: Int, columns: Int) {
        guard (1...9).contains(rows), (1...9).contains(columns) else { return nil }
        self.rows = rows
        self.columns = columns
    }

    public func canvasRect(center: Vec2) -> RectD {
        let width = max(120, Double(columns) * 320 / 3)
        let height = max(48, Double(rows) * 40)
        return RectD(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    // The editor has already removed the leading slash from the query.
    public init?(query: String) {
        let parts = query.split(omittingEmptySubsequences: false) { $0 == "x" || $0 == "X" || $0 == "×" }
        guard parts.count == 2, parts[0].count == 1, parts[1].count == 1,
              let r = Int(parts[0]), let c = Int(parts[1]) else { return nil }
        self.init(rows: r, columns: c)
    }
}

private func tableNumber(_ text: String) -> Decimal? {
    // Require the entire value to be a decimal. Decimal(string:) accepts prefixes.
    let magnitude = text.first == "-" ? text.dropFirst() : text[...]
    let parts = magnitude.split(separator: ".", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count),
          parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
          let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
          !value.isNaN else { return nil }
    return value
}

private func summaryNumber(_ value: TableValue) -> Decimal? {
    switch value {
    case .number(let n):
        return Decimal(string: String(n), locale: Locale(identifier: "en_US_POSIX"))
    case .text(let s):
        return tableNumber(s.trimmingCharacters(in: .whitespacesAndNewlines))
    default:
        return nil
    }
}

public struct TableSelectionSummary: Sendable {
    public let count: Int
    public let populated: Int
    public let sum: Decimal
    public let product: Decimal?
    public let minimum: Decimal?
    public let maximum: Decimal?
    public let median: Decimal?
    public let mode: Decimal?
    public var average: Decimal? { count == 0 ? nil : sum / Decimal(count) }

    public init(_ values: [String]) {
        self.init(evaluated: values.map(TableValue.text))
    }

    public init(evaluated values: [TableValue]) {
        let numbers = values.compactMap(summaryNumber).sorted()
        count = numbers.count
        populated = values.filter { $0 != .text("") }.count
        sum = numbers.reduce(Decimal.zero, +)
        product = numbers.isEmpty ? nil : numbers.reduce(Decimal(1), *)
        minimum = numbers.first
        maximum = numbers.last
        let middle = numbers.count / 2
        if numbers.isEmpty {
            median = nil
        } else if numbers.count.isMultiple(of: 2) {
            median = (numbers[middle - 1] + numbers[middle]) / 2
        } else {
            median = numbers[middle]
        }
        var best: Decimal?
        var longest = 1
        var run = 0
        var previous: Decimal?
        for number in numbers {
            run = previous == number ? run + 1 : 1
            if run > longest {
                best = number
                longest = run
            }
            previous = number
        }
        mode = best
    }
}

public extension VeritasTableObject {
    enum Direction: CaseIterable, Sendable {
        case above, below, left, right
    }

    func summary(fromRow row: Int, column: Int, toward direction: Direction) -> TableSelectionSummary {
        let values = cells.filter { cell in
            switch direction {
            case .above: return cell.col == column && cell.row < row && (!hasHeaderRow || cell.row > 0)
            case .below: return cell.col == column && cell.row > row
            case .left: return cell.row == row && cell.col < column && (!hasHeaderColumn || cell.col > 0)
            case .right: return cell.row == row && cell.col > column
            }
        }
        let calculation = TableCalculation(self)
        return TableSelectionSummary(evaluated: values.map { calculation.value(at: TableAddress($0.row, $0.col)) })
    }

    mutating func moveRow(from source: Int, to destination: Int) {
        guard !isLocked, (0..<rows).contains(source), (0..<rows).contains(destination) else { return }
        let positions = (0..<rows).map { Self.movedIndex($0, from: source, to: destination) }
        remapFormulas(rows: true, edit: .reorder(positions))
        for i in cells.indices where positions.indices.contains(cells[i].row) {
            cells[i].row = positions[cells[i].row]
        }
    }

    mutating func moveColumn(from source: Int, to destination: Int) {
        guard !isLocked, (0..<columns).contains(source), (0..<columns).contains(destination) else { return }
        let positions = (0..<columns).map { Self.movedIndex($0, from: source, to: destination) }
        remapFormulas(rows: false, edit: .reorder(positions))
        if var widths = columnWidths {
            let moved = widths.remove(at: source)
            widths.insert(moved, at: destination)
            columnWidths = widths
        }
        if var colIDs = docsColumnIDs, colIDs.indices.contains(source), colIDs.indices.contains(destination) {
            let movedID = colIDs.remove(at: source)
            colIDs.insert(movedID, at: destination)
            docsColumnIDs = colIDs
        }
        for i in cells.indices where positions.indices.contains(cells[i].col) {
            cells[i].col = positions[cells[i].col]
        }
    }

    /// Supported ordinary-table summary footer operations keyed by stable column IDs (8P.6 / P12 / R10).
    /// Computed strictly outside `rows`/`cells` so data ranges, formulas and `COUNT` are never affected.
    enum DocsSummaryOperation: String, CaseIterable, Codable, Sendable {
        case sum, average, min, max, count, populated

        public var label: String {
            switch self {
            case .sum: return "Sum"
            case .average: return "Average"
            case .min: return "Min"
            case .max: return "Max"
            case .count: return "Count"
            case .populated: return "Populated"
            }
        }
    }

    var hasDocsSummaryFooter: Bool {
        !(docsColumnSummaries?.isEmpty ?? true)
    }

    mutating func ensureDocsColumnIDs() -> [UUID] {
        if let existing = docsColumnIDs, existing.count == columns { return existing }
        var ids = docsColumnIDs ?? []
        if ids.count > columns { ids = Array(ids.prefix(columns)) }
        while ids.count < columns { ids.append(UUID()) }
        docsColumnIDs = ids
        return ids
    }

    mutating func setDocsColumnSummary(_ operation: DocsSummaryOperation?, column: Int) {
        guard !isLocked, (0..<columns).contains(column) else { return }
        let ids = ensureDocsColumnIDs()
        let colID = ids[column]
        if let operation {
            var map = docsColumnSummaries ?? [:]
            map[colID] = operation.rawValue
            docsColumnSummaries = map
        } else {
            docsColumnSummaries?[colID] = nil
            if docsColumnSummaries?.isEmpty == true { docsColumnSummaries = nil }
        }
    }

    func docsColumnSummary(forColumn column: Int) -> (operation: DocsSummaryOperation, formatted: String)? {
        guard let map = docsColumnSummaries, let ids = docsColumnIDs,
              ids.indices.contains(column),
              let raw = map[ids[column]],
              let op = DocsSummaryOperation(rawValue: raw) else { return nil }
        let firstDataRow = hasHeaderRow ? 1 : 0
        let calculation = TableCalculation(self)
        var values = [TableValue]()
        if firstDataRow < rows {
            for r in firstDataRow..<rows {
                values.append(calculation.value(at: TableAddress(r, column)))
            }
        }
        let summary = TableSelectionSummary(evaluated: values)
        let format: (Decimal) -> String = { NSDecimalNumber(decimal: $0).stringValue }
        let text: String
        switch op {
        case .sum: text = format(summary.sum)
        case .average: text = summary.average.map(format) ?? "—"
        case .min: text = summary.minimum.map(format) ?? "—"
        case .max: text = summary.maximum.map(format) ?? "—"
        case .count: text = "\(summary.count)"
        case .populated: text = "\(summary.populated)"
        }
        return (op, text)
    }

    private static func movedIndex(_ index: Int, from source: Int, to destination: Int) -> Int {
        if index == source { return destination }
        if source < index && index <= destination { return index - 1 }
        if destination <= index && index < source { return index + 1 }
        return index
    }

    mutating func sortRows(byColumn column: Int, ascending: Bool, keepingFirstRow: Bool) {
        let first = hasHeaderRow || keepingFirstRow ? 1 : 0
        guard !isLocked, rows > first + 1, (0..<columns).contains(column) else { return }
        let calculation = TableCalculation(self)
        var keys = Array(repeating: "", count: rows)
        for cell in cells where cell.col == column && keys.indices.contains(cell.row) {
            keys[cell.row] = calculation.value(at: TableAddress(cell.row, column)).display.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let numbers = keys.indices.map { summaryNumber(calculation.value(at: TableAddress($0, column))) }
        let order = (first..<rows).sorted { a, b in
            if keys[a].isEmpty != keys[b].isEmpty { return keys[b].isEmpty }
            switch (numbers[a], numbers[b]) {
            case let (x?, y?):
                if x != y { return ascending ? x < y : x > y }
            case (_?, nil): return ascending
            case (nil, _?): return !ascending
            case (nil, nil):
                let comparison = keys[a].localizedCaseInsensitiveCompare(keys[b])
                if comparison != .orderedSame {
                    return comparison == (ascending ? .orderedAscending : .orderedDescending)
                }
            }
            return a < b
        }
        var positions = Array(0..<rows)
        for (offset, oldRow) in order.enumerated() { positions[oldRow] = first + offset }
        remapFormulas(rows: true, edit: .reorder(positions))
        for i in cells.indices where positions.indices.contains(cells[i].row) {
            cells[i].row = positions[cells[i].row]
        }
    }

    mutating func clearFormatting(where selected: (Int, Int) -> Bool) {
        guard !isLocked else { return }
        for i in cells.indices {
            let cell = cells[i]
            guard selected(cell.row, cell.col) else { continue }
            cells[i] = VeritasTableCell(id: cell.id, row: cell.row, col: cell.col, text: cell.text)
            cells[i].docsPageID = cell.docsPageID
            cells[i].isFormula = cell.isFormula
            cells[i].spreadsheetFormula = cell.spreadsheetFormula
        }
    }
}
