import Foundation

/// The same local edges drive rendering, hit tests and export at any scale.
public struct TableColumnLayout {
    private let edges: [CGFloat]

    init(columns: Int, widths: [Double]?, width: CGFloat) {
        let count = max(1, columns)
        let extent = width.isFinite ? max(0, width) : 0
        if let widths, Self.valid(widths, count: count) {
            let total = widths.reduce(0, +)
            var sum = 0.0
            var positions: [CGFloat] = [0]
            for value in widths {
                sum += value
                positions.append(extent * CGFloat(sum / total))
            }
            edges = positions
        } else {
            edges = (0...count).map { extent * CGFloat($0) / CGFloat(count) }
        }
    }

    static func valid(_ widths: [Double], count: Int) -> Bool {
        guard widths.count == count, count > 1 else { return false }
        let total = widths.reduce(0, +)
        return total.isFinite && total > 0 && widths.allSatisfy { $0 / total > Double.ulpOfOne }
    }

    public func edge(_ index: Int) -> CGFloat { edges[min(max(index, 0), edges.count - 1)] }
    public func width(_ column: Int) -> CGFloat { edge(column + 1) - edge(column) }
    public func center(_ column: Int) -> CGFloat { (edge(column) + edge(column + 1)) / 2 }
    public func span(_ columns: ClosedRange<Int>) -> CGFloat {
        edge(columns.upperBound + 1) - edge(columns.lowerBound)
    }

    /// Internal edges belong to the column on their right. Clamp drags outside the grid.
    public func column(at x: CGFloat) -> Int {
        var low = 0
        var high = edges.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if x < edges[mid] { high = mid } else { low = mid }
        }
        return low
    }
}

public extension VeritasTableObject {
    static let defaultBorderColor = ColorRGBA(r: 0.55, g: 0.58, b: 0.64)
    static let defaultBorderWidth = 1.25

    var hasCustomBorder: Bool {
        borderColor != Self.defaultBorderColor || borderWidth != Self.defaultBorderWidth
    }

    func columnLayout(width: CGFloat) -> TableColumnLayout {
        TableColumnLayout(columns: columns, widths: columnWidths, width: width)
    }

    /// Adjust just the two neighbours. Allow narrow imported or scaled columns to grow
    /// without forcing their dividers to jump to the minimum on first contact.
    mutating func resizeDivider(_ index: Int, by delta: Double) {
        guard !isLocked, index > 0, index < columns, delta.isFinite, rect.width > 0 else { return }
        var widths = currentColumnWidths
        let minimum = min(32, rect.width / Double(columns) / 2)
        let change = min(max(0, widths[index] - minimum),
                         max(min(0, minimum - widths[index - 1]), delta))
        guard abs(change) > 1e-8 else { return }
        widths[index - 1] += change
        widths[index] -= change
        storeWidths(widths)
    }

    /// Return one column to an equal share. Spread the difference over the other
    /// columns in proportion to their available space without shrinking the table.
    mutating func resetColumnWidth(_ column: Int) {
        guard !isLocked, columnWidths != nil, (0..<columns).contains(column), columns > 1 else { return }
        var widths = currentColumnWidths
        let target = rect.width / Double(columns)
        let difference = target - widths[column]
        guard abs(difference) > 1e-8 else { return }
        let floor = difference > 0 ? min(32, target / 2) : 0
        let available = widths.indices.map { $0 == column ? 0 : max(0, widths[$0] - floor) }
        let total = available.reduce(0, +)
        guard total > 0 else { return }
        for i in widths.indices { widths[i] -= difference * (available[i] / total) }
        widths[column] = target
        storeWidths(widths)
    }

    mutating func equalizeColumns() {
        if !isLocked { columnWidths = nil }
    }

    /// Leave default header tint to the rendering surface. Bands start on the
    /// second body row and follow visible positions, even after sorting.
    func fillColor(for cell: VeritasTableCell) -> ColorRGBA? {
        if let color = cell.fillColor { return color }
        if isHeader(row: cell.row, col: cell.col) { return headerColor }
        return (cell.row - (hasHeaderRow ? 1 : 0)).isMultiple(of: 2) ? nil : bandColor
    }

    mutating func resetTableAppearance() {
        guard !isLocked else { return }
        headerColor = nil
        bandColor = nil
        borderColor = Self.defaultBorderColor
        borderWidth = Self.defaultBorderWidth
    }
}

extension VeritasTableObject {
    var currentColumnWidths: [Double] {
        let layout = columnLayout(width: CGFloat(rect.width))
        return (0..<columns).map { Double(layout.width($0)) }
    }

    mutating func storeWidths(_ widths: [Double]) {
        guard TableColumnLayout.valid(widths, count: columns),
              widths.contains(where: { abs($0 - widths[0]) > 1e-8 }) else {
            columnWidths = nil
            return
        }
        columnWidths = widths
    }
}
