import Foundation
import DocumentModel
import FileParsers

/// Preserve the existing page layout. Each page has independent, table-local
/// addresses. Only link references that are represented in the same table.
enum SpreadsheetTableImporter {
    struct Part: Identifiable, Sendable {
        let name: String
        let table: VeritasTableObject
        var id: UUID { table.id }
    }

    static func parts(from workbook: ParsedWorkbook,
                      shouldCancel: (@Sendable () -> Bool)? = nil) throws -> [Part] {
        let rowsPerPage = 28
        var parts = [Part]()
        var cumulativeY = 0.0

        for sheet in workbook.sheets where !sheet.rows.isEmpty {
            let columnCount = max(1, sheet.rows.map(\.count).max() ?? 1)
            for first in stride(from: 1, to: max(2, sheet.rows.count), by: rowsPerPage) {
                if shouldCancel?() == true { throw CancellationError() }
                let rowIndices = [0] + Array(first..<min(first + rowsPerPage, sheet.rows.count))
                let localRows = Dictionary(uniqueKeysWithValues: rowIndices.enumerated().map { ($1, $0) })
                let pageIndex = parts.count
                let width = max(612.0, min(1_400.0, Double(columnCount) * 92.0 + 48.0))
                let height = 792.0
                let pageTopY = cumulativeY
                cumulativeY += height + VeritasPageLayout.gap

                let rowCount = rowIndices.count
                var cells = [VeritasTableCell]()
                cells.reserveCapacity(rowCount * columnCount)
                for (row, worksheetRow) in rowIndices.enumerated() {
                    let values = sheet.rows[worksheetRow]
                    for col in 0..<columnCount {
                        var cell = VeritasTableCell(row: row, col: col,
                                                    text: col < values.count ? values[col] : "",
                                                    fontSize: columnCount > 10 ? 11 : 13,
                                                    isBold: row == 0)
                        if let formula = sheet.formulas[worksheetRow]?[col] {
                            cell.importSpreadsheetFormula(formula.expression, worksheet: sheet.name,
                                worksheetRow: worksheetRow, localRows: localRows, columns: columnCount,
                                cachedValue: formula.cachedValue, kind: formula.kind, sharedIndex: formula.sharedIndex)
                        }
                        cells.append(cell)
                    }
                }

                let table = VeritasTableObject(
                    rect: RectD(x: 24, y: pageTopY + 24, width: width - 48, height: height - 48),
                    rows: rowCount,
                    columns: columnCount,
                    cells: cells,
                    pageIndex: pageIndex,
                    zOrder: 12,
                    placement: .floating
                )
                let label = sheet.rows.count > rowsPerPage + 1
                    ? "\(sheet.name) · rows \(first + 1)–\(first + rowCount - 1)" : sheet.name
                parts.append(Part(name: label, table: table))
            }
        }
        guard !parts.isEmpty else { throw FileParseError.missingContent("worksheet cells") }
        return parts
    }

    static func document(from workbook: ParsedWorkbook, title: String, subjectId: UUID?,
                         shouldCancel: (@Sendable () -> Bool)? = nil) throws -> VeritasDocument {
        let tables = try parts(from: workbook, shouldCancel: shouldCancel).map(\.table)
        let pages = tables.map {
            VeritasPage(index: $0.pageIndex, width: $0.rect.width + 48, height: $0.rect.height + 48)
        }

        var document = VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .seamless,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: pages,
            tables: tables
        )
        document.modifiedAt = Date()
        return document
    }
}
