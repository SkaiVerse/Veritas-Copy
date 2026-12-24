import SwiftUI
import UIKit
import DocumentModel

/// Keep the whole selection and its table styling in one cancellable edit.
struct TableAppearanceSheet: View {
    private let docs: Bool
    private let valid: (VeritasTableObject) -> Bool
    @State private var tab: DocsStyleTab
    @State private var stale = false
    let original: VeritasTableObject
    let range: VeritasTableCellRange
    let apply: (VeritasTableObject) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: VeritasTableObject
    @State private var column: Int

    init(table: VeritasTableObject, range: VeritasTableCellRange,
         docsTab: DocsStyleTab? = nil, valid: @escaping (VeritasTableObject) -> Bool = { _ in true },
         apply: @escaping (VeritasTableObject) -> Void) {
        docs = docsTab != nil
        self.valid = valid
        _tab = State(initialValue: docsTab ?? .cell)
        self.original = table
        self.range = range
        self.apply = apply
        _draft = State(initialValue: table)
        _column = State(initialValue: min(max(0, range.colRange.lowerBound), table.columns - 1))
    }

    var body: some View {
        NavigationStack {
            Form {
                if docs {
                    Section {
                        Picker("Style", selection: $tab) {
                            ForEach(DocsStyleTab.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        if stale || !valid(original) {
                            Label("Locked or changed. Reopen Style.", systemImage: "lock")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !docs || tab != .format {
                    Section("Preview") {
                        TableStylePreview(table: draft, range: range, column: $column)
                    }
                }
                if !docs || tab == .table {
                    if docs {
                        Section("Headers") {
                            Toggle("Header Row", isOn: Binding(get: { draft.hasHeaderRow }, set: {
                                draft.setHeaders(row: $0, column: draft.hasHeaderColumn)
                            }))
                            Toggle("Header Column", isOn: Binding(get: { draft.hasHeaderColumn }, set: {
                                draft.setHeaders(row: draft.hasHeaderRow, column: $0)
                            }))
                        }
                    }
                    if draft.columns > 1 { columnControls }
                }
                if !docs || tab == .cell {
                    Section(docs ? "Selected cells · \(range.cellCount)" : "Selected cells · \(range.displayBadge)") {
                        if docs { DocsCellTraits(table: $draft, range: range) }
                        cellColor("Text", key: \.textColor, fallback: .black)
                        cellColor("Fill", key: \.fillColor, fallback: ColorRGBA(hex: "#FFCB66", alpha: 0.35))
                        if docs {
                            Button("Clear Cell Formatting · \(range.cellCount)") {
                                draft.clearFormatting { range.contains(row: $0, col: $1) }
                            }
                        }
                    }
                }
                if !docs || tab == .table { tableControls }
                if docs && tab == .format {
                    TableNumberFormatSheet(table: draft, range: range, inline: true) { format in
                        if format == nil {
                            draft.setNumberFormat(nil) { range.contains(row: $0, col: $1) }
                        } else {
                            draft.applyDocsTrait(\.numberFormat, value: format, range: range)
                        }
                    }
                }
            }
            .navigationTitle(docs ? "Style · \(range.docsLabel)" : "Table Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard valid(original) else { stale = true; return }
                        apply(draft)
                        dismiss()
                    }
                    .disabled(draft == original || stale || !valid(original))
                }
            }
        }
    }

    private var columnControls: some View {
        let layout = draft.columnLayout(width: CGFloat(draft.rect.width))
        let divider = min(column + 1, draft.columns - 1)
        let sign = column == divider ? -1.0 : 1.0
        return Section {
            Picker("Column", selection: $column) {
                ForEach(0..<draft.columns, id: \.self) { i in
                    Text("Column \(i + 1)").tag(i)
                }
            }
            Stepper("Width · \(Double(layout.width(column)).formatted(.number.precision(.fractionLength(1)))) pt",
                    onIncrement: { draft.resizeDivider(divider, by: sign) },
                    onDecrement: { draft.resizeDivider(divider, by: -sign) })
            Button("Reset Column Width") { draft.resetColumnWidth(column) }
                .disabled(draft.columnWidths == nil)
            Button("Equalize All Columns") { draft.equalizeColumns() }
                .disabled(draft.columnWidths == nil)
        } header: {
            Text("Column width")
        } footer: {
            Text("Drag the handles along the top of the table to resize adjacent columns. The table keeps its overall width.")
        }
    }

    private var tableControls: some View {
        Section {
            Toggle("Alternating Rows", isOn: Binding(
                get: { draft.bandColor != nil },
                set: { draft.bandColor = $0 ? ColorRGBA(hex: "#5B88CE", alpha: 0.13) : nil }
            ))
            if let band = draft.bandColor {
                colorPicker("Row Tint", band) { draft.bandColor = $0 }
            }
            if draft.hasHeaderRow || draft.hasHeaderColumn {
                colorPicker("Header Tint", draft.headerColor ?? ColorRGBA(hex: "#5B88CE", alpha: 0.25)) {
                    draft.headerColor = $0
                }
                if draft.headerColor != nil {
                    Button("Use Automatic Header Tint") { draft.headerColor = nil }
                }
            }
            colorPicker("Grid Color", draft.borderColor) { draft.borderColor = $0 }
            Stepper(value: $draft.borderWidth, in: 1...4, step: 0.25) {
                Text("Grid Weight · \(draft.borderWidth.formatted()) pt")
            }
            Button("Reset Table Appearance") { draft.resetTableAppearance() }
                .disabled(!draft.hasCustomBorder && draft.headerColor == nil && draft.bandColor == nil)
        } header: {
            Text("Whole table")
        } footer: {
            Text("Cell fills take priority over header and row tints. Reset keeps column widths, headers and individual cell formatting.")
        }
    }

    private func cellColor(_ title: String, key: WritableKeyPath<VeritasTableCell, ColorRGBA?>,
                           fallback: ColorRGBA) -> some View {
        let colors = Set(draft.cells.filter { range.contains(row: $0.row, col: $0.col) }.map { $0[keyPath: key] })
        let current = colors.count == 1 ? colors.first ?? nil : nil
        let label = colors.count > 1 ? "\(title) · Mixed" : (current == nil ? "\(title) · Automatic" : title)
        return Group {
            if docs {
                DocsColorStrip(title: title, mixed: colors.count > 1, current: current) { color in
                    VeritasTableRangeHelper.applyColor(color, key: key, to: &draft, range: range)
                }
            }
            colorPicker(label, current ?? fallback) { color in
                VeritasTableRangeHelper.applyColor(color, key: key, to: &draft, range: range)
            }
            if current != nil || colors.count > 1 {
                Button("Use Automatic \(title)") {
                    VeritasTableRangeHelper.applyColor(nil, key: key, to: &draft, range: range)
                }
            }
        }
    }

    private func colorPicker(_ title: String, _ value: ColorRGBA,
                             update: @escaping (ColorRGBA) -> Void) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(rgba: value) },
            set: { color in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                    update(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a)))
                }
            }
        ))
    }
}

/// Address labels make even empty cells visible. Include the selection and
/// leading rows so header and band changes can be compared before applying.
private struct TableStylePreview: View {
    let table: VeritasTableObject
    let range: VeritasTableCellRange
    @Binding var column: Int

    var body: some View {
        let rows = Set([0, 1, 2, range.rowRange.lowerBound].filter { (0..<table.rows).contains($0) }).sorted()
        GeometryReader { proxy in
            let layout = table.columnLayout(width: proxy.size.width)
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<table.columns, id: \.self) { c in
                            sample(table.cell(row: r, col: c), width: layout.width(c))
                                .onTapGesture { column = c }
                        }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if table.columns > 1 {
                    Capsule().fill(Color.accentColor)
                        .frame(width: layout.width(column), height: 3)
                        .offset(x: layout.edge(column), y: -7)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 26 * CGFloat(rows.count))
        .padding(.vertical, 8)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func sample(_ cell: VeritasTableCell, width: CGFloat) -> some View {
        let header = table.isHeader(row: cell.row, col: cell.col)
        let fill = table.fillColor(for: cell).map { Color(rgba: $0) }
        return Text(TableAddress(cell.row, cell.col).name)
            .font(.caption.weight(header || cell.isBold ? .bold : .regular))
            .foregroundStyle(Color(rgba: cell.textColor ?? .black))
            .lineLimit(1)
            .frame(width: width, height: 26)
            .background(fill ?? (header ? Color.accentColor.opacity(0.14) : Color.clear))
            .background(Color.white)
            .overlay(Rectangle().stroke(Color(rgba: table.borderColor), lineWidth: CGFloat(table.borderWidth)))
            .clipped()
            .contentShape(Rectangle())
    }
}
