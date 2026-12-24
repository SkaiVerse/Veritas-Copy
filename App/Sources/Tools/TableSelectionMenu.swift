import SwiftUI
import UIKit
import DocumentModel

/// The existing selection badge is the entry point in both editors.
struct TableSelectionMenu: View {
    let table: VeritasTableObject
    let range: VeritasTableCellRange
    let startFormula: (VeritasTableCell) -> Void
    let commit: (VeritasTableObject) -> Void
    @Environment(\.convertTable) private var convertTable
    @State private var appearanceGrid: VeritasTableObject?
    @State private var formattingGrid: VeritasTableObject?
    @State private var summary: TableSelectionSummary?
    @State private var summaryTitle = "Selection"

    var body: some View {
        Menu {
            Button {
                summaryTitle = range.displayBadge
                let values = table.cells.filter { range.contains(row: $0.row, col: $0.col) }
                let calculation = TableCalculation(table)
                summary = TableSelectionSummary(evaluated: values.map { calculation.value(at: TableAddress($0.row, $0.col)) })
            } label: {
                Label("Calculate Selection", systemImage: "sum")
            }
            if range.cellCount == 1 {
                let row = range.rowRange.lowerBound
                let col = range.colRange.lowerBound
                if !table.isLocked {
                    let cell = table.cell(row: row, col: col)
                    Button { startFormula(cell) } label: {
                        Label(cell.isFormula == true ? "Edit Formula" : "Insert Formula", systemImage: "function")
                    }
                }
                Menu("Calculate From Here") {
                    if row > 0 { directionButton("Above", .above) }
                    if row + 1 < table.rows { directionButton("Below", .below) }
                    if col > 0 { directionButton("Left", .left) }
                    if col + 1 < table.columns { directionButton("Right", .right) }
                }
                .disabled(table.rows == 1 && table.columns == 1)
            }
            Section {
                Button("Copy Values") {
                    _ = VeritasTableRangeHelper.copyTSV(from: table, range: range)
                }
                Button(range.cellCount == 1 ? "Copy Formula" : "Copy Formulas") {
                    _ = VeritasTableRangeHelper.copyTSV(from: table, range: range, formulas: true)
                }
                .disabled(!table.cells.contains { $0.isFormula == true && range.contains(row: $0.row, col: $0.col) })
                if !table.isLocked {
                    Button("Paste Cells") {
                        change { VeritasTableRangeHelper.pasteClipboard(into: &$0, startingAt: range) }
                    }
                }
            }
            if !table.isLocked && range.cellCount > 0 {
                if let convertTable {
                    Button { convertTable(table) } label: {
                        Label("Convert Table to Collection…", systemImage: "rectangle.stack.badge.plus")
                    }
                }
                Button {
                    formattingGrid = table
                } label: {
                    Label("Number Format", systemImage: "number")
                }
                Button {
                    appearanceGrid = table
                } label: {
                    Label("Table Appearance", systemImage: "paintpalette")
                }
                Menu("Headers") {
                    Button {
                        change { $0.setHeaders(row: !table.hasHeaderRow, column: table.hasHeaderColumn) }
                    } label: {
                        Label("Header Row", systemImage: table.hasHeaderRow ? "checkmark" : "rectangle.topthird.inset.filled")
                    }
                    Button {
                        change { $0.setHeaders(row: table.hasHeaderRow, column: !table.hasHeaderColumn) }
                    } label: {
                        Label("Header Column", systemImage: table.hasHeaderColumn ? "checkmark" : "rectangle.leftthird.inset.filled")
                    }
                }
                if range.colRange.count == 1 && table.rows > (table.hasHeaderRow ? 2 : 1) {
                    Menu("Sort Rows by Column \(range.colRange.lowerBound + 1)") {
                        if !table.hasHeaderRow {
                            Section("All Rows") { sortActions(keepingFirstRow: false) }
                        }
                        if table.rows > 2 {
                            Section("Keep First Row Fixed") { sortActions(keepingFirstRow: true) }
                        }
                    }
                }
                if range.rowRange.count == 1 && table.rows > 1 {
                    let row = range.rowRange.lowerBound
                    Button("Move Row Up") { change { $0.moveRow(from: row, to: row - 1) } }
                        .disabled(row == 0)
                    Button("Move Row Down") { change { $0.moveRow(from: row, to: row + 1) } }
                        .disabled(row == table.rows - 1)
                }
                if range.colRange.count == 1 && table.columns > 1 {
                    let col = range.colRange.lowerBound
                    Button("Move Column Left") { change { $0.moveColumn(from: col, to: col - 1) } }
                        .disabled(col == 0)
                    Button("Move Column Right") { change { $0.moveColumn(from: col, to: col + 1) } }
                        .disabled(col == table.columns - 1)
                }
                Button("Clear Formatting") {
                    change { grid in
                        grid.clearFormatting { range.contains(row: $0, col: $1) }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(range.displayBadge)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.caption.weight(.bold).monospacedDigit())
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .accessibilityLabel("Table actions, \(range.displayBadge)")
        .accessibilityValue("\(range.cellCount) selected, \(table.rows) rows, \(table.columns) columns")
        .accessibilityHint("Calculate, format, resize columns, style tables, set headers, sort or move cells")
        .sheet(item: $appearanceGrid) { original in
            TableAppearanceSheet(table: original, range: range) { updated in
                guard original.hasSameGrid(as: table), !table.isLocked else { return }
                commit(updated)
            }
        }
        .sheet(item: $formattingGrid) { original in
            TableNumberFormatSheet(table: original, range: range) { format in
                guard original.hasSameGrid(as: table), !table.isLocked else { return }
                change { grid in
                    grid.setNumberFormat(format) { range.contains(row: $0, col: $1) }
                }
            }
        }
        .popover(isPresented: Binding(get: { summary != nil }, set: { if !$0 { summary = nil } })) {
            if let summary {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(summaryTitle).font(.headline)
                        Text("Tap a result to copy it.").font(.caption).foregroundStyle(.secondary)
                        result("Count", Decimal(summary.count))
                        result("Nonempty", Decimal(summary.populated))
                        result("Sum", summary.sum)
                        result("Product", summary.product)
                        result("Average", summary.average)
                        result("Minimum", summary.minimum)
                        result("Maximum", summary.maximum)
                        result("Median", summary.median)
                        result("Mode", summary.mode)
                    }
                    .padding()
                }
                .frame(width: 280, height: 440)
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    private func directionButton(_ title: String, _ direction: VeritasTableObject.Direction) -> some View {
        Button(title) {
            summaryTitle = "\(title) · \(range.displayBadge)"
            summary = table.summary(fromRow: range.rowRange.lowerBound,
                                    column: range.colRange.lowerBound, toward: direction)
        }
    }

    @ViewBuilder private func sortActions(keepingFirstRow: Bool) -> some View {
        Button("Ascending") {
            change { $0.sortRows(byColumn: range.colRange.lowerBound, ascending: true, keepingFirstRow: keepingFirstRow) }
        }
        Button("Descending") {
            change { $0.sortRows(byColumn: range.colRange.lowerBound, ascending: false, keepingFirstRow: keepingFirstRow) }
        }
    }

    private func change(_ edit: (inout VeritasTableObject) -> Void) {
        var updated = table
        edit(&updated)
        if updated != table { commit(updated) }
    }

    private func result(_ title: String, _ value: Decimal?) -> some View {
        let text: String? = value.flatMap { $0.isNaN ? nil : NSDecimalNumber(decimal: $0).stringValue }
        return Button {
            guard let text else { return }
            UIPasteboard.general.string = text
            summary = nil
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(text ?? "—").monospacedDigit()
            }
            .frame(minHeight: 30)
        }
        .disabled(text == nil)
    }
}
