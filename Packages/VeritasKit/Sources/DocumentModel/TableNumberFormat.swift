import Foundation

/// Presentation only. The same unrounded input feeds references, summaries and sorting.
public struct TableNumberFormat: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case number, currency, percent
    }

    public static let precisionRange = 0...12
    public static let currencies = Locale.Currency.isoCurrencies.map(\.identifier).sorted()
    public let kind: Kind
    public let places: Int
    public let grouping: Bool
    public let currencyCode: String

    public init(_ kind: Kind, places: Int = 2, grouping: Bool = true, currencyCode: String = "USD") {
        self.kind = kind
        self.places = min(Self.precisionRange.upperBound, max(0, places))
        self.grouping = grouping
        let code = currencyCode.uppercased()
        self.currencyCode = kind == .currency && Self.currencies.contains(code) ? code : "USD"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Kind.self, forKey: .kind),
                  places: try c.decodeIfPresent(Int.self, forKey: .places) ?? 2,
                  grouping: try c.decodeIfPresent(Bool.self, forKey: .grouping) ?? true,
                  currencyCode: try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? "USD")
    }

    public func display(_ value: TableValue, locale: Locale = .current) -> String {
        let source: String
        switch value {
        case .number(let n):
            guard n.isFinite else { return value.display }
            source = String(n)
        case .text(let text):
            guard value.numeric != nil else { return text }
            source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            return value.display
        }
        guard let decimal = Decimal(string: source, locale: Locale(identifier: "en_US_POSIX")),
              !decimal.isNaN else { return value.display }
        let digits = NumberFormatStyleConfiguration.Precision.fractionLength(places)
        let groups: NumberFormatStyleConfiguration.Grouping = grouping ? .automatic : .never
        switch kind {
        case .number:
            return decimal.formatted(.number.locale(locale).precision(digits).grouping(groups)
                .rounded(rule: .toNearestOrAwayFromZero))
        case .currency:
            return decimal.formatted(.currency(code: currencyCode).locale(locale).precision(digits)
                .grouping(groups).rounded(rule: .toNearestOrAwayFromZero))
        case .percent:
            return decimal.formatted(.percent.locale(locale).precision(digits).grouping(groups)
                .rounded(rule: .toNearestOrAwayFromZero))
        }
    }
}

public extension VeritasTableObject {
    func isHeader(row: Int, col: Int) -> Bool {
        (hasHeaderRow && row == 0) || (hasHeaderColumn && col == 0)
    }

    mutating func setHeaders(row: Bool, column: Bool) {
        guard !isLocked else { return }
        hasHeaderRow = row
        hasHeaderColumn = column
    }

    mutating func setNumberFormat(_ format: TableNumberFormat?, where selected: (Int, Int) -> Bool) {
        guard !isLocked else { return }
        for i in cells.indices where selected(cells[i].row, cells[i].col) {
            cells[i].numberFormat = format
        }
    }

    /// A menu or sheet can outlive an undo, another pane's edit or a geometry update.
    func hasSameGrid(as other: Self) -> Bool {
        id == other.id && rows == other.rows && columns == other.columns
            && hasHeaderRow == other.hasHeaderRow && hasHeaderColumn == other.hasHeaderColumn
            && columnWidths == other.columnWidths && bandColor == other.bandColor && headerColor == other.headerColor
            && borderColor == other.borderColor && borderWidth == other.borderWidth
            && docsColumnIDs == other.docsColumnIDs && docsColumnSummaries == other.docsColumnSummaries
            && cells == other.cells
    }

    mutating func applyGrid(from updated: Self) {
        guard !isLocked, id == updated.id, rows == updated.rows, columns == updated.columns else { return }
        cells = updated.cells
        columnWidths = updated.columnWidths
        docsColumnIDs = updated.docsColumnIDs
        docsColumnSummaries = updated.docsColumnSummaries
        bandColor = updated.bandColor
        headerColor = updated.headerColor
        borderColor = updated.borderColor
        borderWidth = updated.borderWidth
        setHeaders(row: updated.hasHeaderRow, column: updated.hasHeaderColumn)
    }
}
