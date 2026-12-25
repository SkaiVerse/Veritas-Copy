import SwiftUI
import UIKit
import DocumentModel

extension VeritasTableCellRange {
    func fits(_ table: VeritasTableObject) -> Bool {
        tableID == table.id && cellCount > 0 &&
            rowRange.lowerBound >= 0 && rowRange.upperBound < table.rows &&
            colRange.lowerBound >= 0 && colRange.upperBound < table.columns
    }

    var docsLabel: String {
        if let customCells, customCells.count > 1 {
            let names = customCells.sorted()
                .prefix(3).map { TableAddress($0.row, $0.col).name }
            return names.joined(separator: ", ") + (cellCount > 3 ? "…" : "") + " · \(cellCount)"
        }
        let first = TableAddress(rowRange.lowerBound, colRange.lowerBound).name
        let last = TableAddress(rowRange.upperBound, colRange.upperBound).name
        return first == last ? first : "\(first):\(last) · \(cellCount)"
    }

    var isRectangle: Bool { cellCount == rowRange.count * colRange.count }

    static func axis(_ table: VeritasTableObject, row: Int? = nil, column: Int? = nil) -> Self {
        Self(tableID: table.id, anchorRow: row ?? 0, anchorCol: column ?? 0,
             extentRow: row ?? table.rows - 1, extentCol: column ?? table.columns - 1)
    }
}

extension VeritasTableObject {
    func docsCopy(below y: Double) -> Self {
        var copy = self
        copy.id = UUID()
        copy.groupID = nil
        copy.rect.y = y
        for i in copy.cells.indices { copy.cells[i].id = UUID() }
        return copy
    }
}

enum DocsTableAction {
    case block, edit, writeBelow, clearPick
    case mode(DocsPickMode)
    case select(VeritasTableCellRange?, modify: Bool = false)
    case formula(VeritasTableCell), placement, duplicate, lock, remove, close
    case update(VeritasTableObject, keepSelection: Bool)
}

enum DocsStyleTab: String, Identifiable, CaseIterable {
    case cell = "Cell", table = "Table", format = "Format"
    var id: Self { self }
}

struct DocsStyleRequest: Identifiable {
    let id = UUID()
    let tab: DocsStyleTab
    let table: VeritasTableObject
    let selection: VeritasTableCellRange?

    func accepts(_ live: VeritasTableObject, selection current: VeritasTableCellRange?) -> Bool {
        !live.isLocked && table == live && current == selection && selection?.fits(live) != false
    }
}

private struct DocsPendingAction: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let destructive: Bool
    let perform: () -> Void
}

private struct DocsSummary: Identifiable {
    let id = UUID()
    let title: String
    let values: TableSelectionSummary
}

private struct DocsTableControlStyle: ViewModifier {
    let modern: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if modern { content.buttonStyle(DocsTableButtonStyle()) }
        else { content.buttonStyle(.bordered) }
    }
}

private struct DocsTableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8)
            .frame(minWidth: 38, minHeight: 38)
            .foregroundStyle(Color.primary)
            .background(Color.secondary.opacity(configuration.isPressed ? 0.16 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The bar belongs to the receiving pane and never scales with the document.
struct DocsTableBar: View {
    let table: VeritasTableObject
    let selection: VeritasTableCellRange?
    let modifying: Bool
    var canSelectBlock = false
    var modern = false
    var pickingRange = false
    var popup = false
    @State private var structure = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var mode: DocsPickMode { modifying ? .cells : (pickingRange ? .range : .normal) }
    let valid: (VeritasTableObject, VeritasTableCellRange?) -> Bool
    let perform: (DocsTableAction) -> Void
    @Environment(\.convertTable) private var convertTable
    @State private var style: DocsStyleRequest?
    @State private var summary: DocsSummary?
    @State private var pending: DocsPendingAction?

    private var range: VeritasTableCellRange { selection ?? .axis(table) }
    private var label: String {
        if let selection { return selection.docsLabel }
        if mode != .normal { return "0 cells" }
        return "Table · \(table.rows) × \(table.columns)"
    }

    private var strip: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Select Table") { perform(.select(nil)) }
                if canSelectBlock && table.isAnchored && !table.isLocked {
                    Button("Select Block") { perform(.block) }
                }
                if !table.isLocked {
                    Button("All Cells") { perform(.select(.axis(table))) }
                    axisPicker(rows: true)
                    axisPicker(rows: false)
                    if modern {
                        modeButtons
                        if table.isAnchored { Button("Write Below") { perform(.writeBelow) } }
                    } else {
                        Button(modifying ? "Finish Selecting" : "Select Cells") {
                            perform(.select(selection ?? .init(tableID: table.id, anchorRow: 0, anchorCol: 0),
                                            modify: !modifying))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if table.isLocked { Image(systemName: "lock.fill") }
                    VStack(alignment: .leading, spacing: 1) {
                        if modern && mode != .normal {
                            Text(mode == .range ? "Select Range" : "Select Cells").font(.caption2)
                        }
                        Text(label).monospacedDigit().lineLimit(1)
                    }
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 9).frame(minHeight: 44)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("Selection, \(label), \(selection?.cellCount ?? (mode == .normal ? range.cellCount : 0)) cells")
            .accessibilityValue(table.isLocked ? "Locked" : (pickingRange ? "Select Range" : (modifying ? "Select Cells" : "Unlocked")))
            .frame(maxWidth: 178)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if modern && !table.isLocked {
                        if mode == .normal && selection?.cellCount == 1 {
                            Button { showStyle(.cell) } label: { Text("Aa").font(.body.weight(.medium)) }
                                .accessibilityLabel("Cell formatting")
                            Menu {
                                Button("Insert Row") { insert(true, range.rowRange.upperBound + 1) }
                                Button("Insert Column") { insert(false, range.colRange.upperBound + 1) }
                            } label: { Image(systemName: "tablecells.badge.ellipsis") }
                            .accessibilityLabel("Insert row or column")
                            formulaButton
                            Button { perform(.edit) } label: { Image(systemName: "square.and.pencil") }
                                .accessibilityLabel("Edit cell")
                        }
                        modeButtons
                    }
                    if !table.isLocked && (selection != nil || mode == .normal) {
                        if selection != nil { LazyTypeErasedNode { cellTools } }
                        Button { showStyle(selection == nil ? .table : .cell) } label: {
                            Label("Style", systemImage: "paintbrush")
                        }
                        Button("Format", systemImage: "number") { showStyle(.format) }
                    }
                    if selection != nil || mode == .normal {
                        calculationMenu
                        clipboard
                        if !table.isLocked {
                            axisMenu(rows: true)
                            axisMenu(rows: false)
                            if selection != nil { sortMenu }
                            if modern {
                                Button("Add Row", systemImage: "plus") { insert(true, table.rows) }
                                Button("Add Column", systemImage: "plus") { insert(false, table.columns) }
                                if table.isAnchored { Button("Write Below") { perform(.writeBelow) } }
                            }
                        }
                        tableMenu
                    }
                }
                .modifier(DocsTableControlStyle(modern: modern))
                .controlSize(.regular)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: true, vertical: false)
            }
            Button { perform(modern && mode != .normal ? .mode(.normal) : .close) } label: {
                Image(systemName: "checkmark").bold().frame(width: 34, height: 34)
                    .foregroundStyle(modern ? Color.white : Color.accentColor)
                    .background(modern ? Color.cyan : Color.clear, in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(mode == .normal ? "Finish table editing" : "Done selecting")
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    var body: some View {
        Group {
            if popup { actionPanel } else { strip }
        }
        .popover(item: $style) { request in
            TableAppearanceSheet(table: request.table, range: request.selection ?? .axis(request.table),
                                 docsTab: request.tab, valid: { valid($0, request.selection) }) { result in
                guard request.accepts(table, selection: selection), valid(request.table, request.selection) else { return }
                perform(.update(result, keepSelection: true))
            }
            .frame(idealWidth: 390, idealHeight: 630)
            .presentationCompactAdaptation(.sheet)
        }
        .popover(item: $summary) { snapshot in
            DocsSummaryView(snapshot: snapshot)
                .frame(idealWidth: 330, idealHeight: 536)
                .presentationCompactAdaptation(.sheet)
        }
        .alert(pending?.title ?? "", isPresented: Binding(get: { pending != nil },
               set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button(item.destructive ? "Confirm" : "Sort", role: item.destructive ? .destructive : nil,
                   action: item.perform)
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func send(_ action: DocsTableAction) {
        if popup { dismiss() }
        perform(action)
    }

    @ViewBuilder private var modeButtons: some View {
        Button("Select Range", systemImage: mode == .range ? "checkmark.rectangle" : "rectangle.dashed") {
            send(.mode(.range))
        }.accessibilityAddTraits(mode == .range ? .isSelected : [])
            .background(mode == .range ? Color.cyan.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        if !popup {
            Button("Select Cells", systemImage: mode == .cells ? "checkmark.square.fill" : "square.on.square") {
                send(.mode(.cells))
            }.accessibilityAddTraits(mode == .cells ? .isSelected : [])
                .background(mode == .cells ? Color.cyan.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        if mode != .normal {
            Button("Clear Selection") { perform(.clearPick) }.disabled(selection == nil)
            Button("Done") { perform(.mode(.normal)) }
        }
    }

    private func tile(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title3)
                Text(name).font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 62)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var actionPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if structure {
                HStack {
                    Button { structure = false } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Back")
                    Text("Edit Table").bold()
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Close")
                }
                structureTools
            } else {
                HStack(spacing: 5) {
                    tile("Edit Table", "tablecells") { structure = true }
                    tile("Select Cells", "rectangle.dashed") { send(.mode(.cells)) }
                    tile("Format", "textformat") { showStyle(.cell) }
                }
                Button("Add Content", systemImage: "plus.circle") { send(.edit) }
                Button("Insert Formula", systemImage: "function") {
                    send(.formula(table.cell(row: range.anchorRow, col: range.anchorCol)))
                }
                Divider()
                modeButtons
                Menu("Actions") { clipboard; tableMenu }
                sortMenu
                Menu("Header") {
                    Button("Header Row", systemImage: table.hasHeaderRow ? "checkmark" : "tablecells") {
                        change { $0.setHeaders(row: !table.hasHeaderRow, column: table.hasHeaderColumn) }
                    }
                    Button("Header Column", systemImage: table.hasHeaderColumn ? "checkmark" : "tablecells") {
                        change { $0.setHeaders(row: table.hasHeaderRow, column: !table.hasHeaderColumn) }
                    }
                }
                Divider()
                Button("Reset Column Size") { change { $0.resetColumnWidth(range.anchorCol) } }
                Button("Clear Cell Style") { change { $0.clearFormatting { range.contains(row: $0, col: $1) } } }
                Button("Clear Cell Contents", role: .destructive) {
                    confirm("Clear contents?", label) {
                        change(keep: false) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
                    }
                }.foregroundStyle(.red)
            }
        }
        .font(.subheadline).buttonStyle(.plain)
        .padding(14).frame(width: 282, alignment: .leading)
        .animation(reduce ? nil : .easeInOut(duration: 0.2), value: structure)
    }

    private var structureTools: some View {
        let r = range.anchorRow, c = range.anchorCol
        return VStack(alignment: .leading, spacing: 14) {
            Button("Insert Row", systemImage: "tablecells.badge.ellipsis") { insert(true, r + 1) }
            Button("Insert Column", systemImage: "rectangle.split.3x1") { insert(false, c + 1) }
            Divider()
            Button("Move Row Up", systemImage: "arrow.up") { move(true, r, r - 1) }.disabled(r == 0)
            Button("Move Row Down", systemImage: "arrow.down") { move(true, r, r + 1) }.disabled(r + 1 >= table.rows)
            Button("Move Column Left", systemImage: "arrow.left") { move(false, c, c - 1) }.disabled(c == 0)
            Button("Move Column Right", systemImage: "arrow.right") { move(false, c, c + 1) }.disabled(c + 1 >= table.columns)
            Divider()
            Button("Delete Row", systemImage: "trash", role: .destructive) {
                confirm("Delete row \(r + 1)?", "This removes the entire row.") {
                    change(keep: false) { _ = VeritasTableRangeHelper.deleteSelectedRows(in: &$0, range: range) }
                }
            }.disabled(table.rows <= 1).foregroundStyle(.red)
            Button("Delete Column", systemImage: "trash", role: .destructive) {
                confirm("Delete column?", "This removes the entire column.") {
                    change(keep: false) { _ = VeritasTableRangeHelper.deleteSelectedColumns(in: &$0, range: range) }
                }
            }.disabled(table.columns <= 1).foregroundStyle(.red)
        }
    }

    private func showStyle(_ tab: DocsStyleTab) {
        style = DocsStyleRequest(tab: tab, table: table, selection: selection)
    }

    private var formulaButton: some View {
        Button {
            perform(.formula(table.cell(row: range.rowRange.lowerBound, col: range.colRange.lowerBound)))
        } label: { Text(modern ? "ƒ(x)" : "ƒx").italic().bold() }.accessibilityLabel("Edit formula")
    }

    private var cellTools: some View {
        Group {
            if range.cellCount == 1 && (!modern || mode != .normal) { formulaButton }
            if !modern {
                Button(modifying ? "Finish Selecting" : "Select Cells", systemImage: modifying ? "checkmark.circle" : "checklist") {
                    perform(.select(range, modify: !modifying))
                }
            }
            Menu {
                Button("Automatic") { change { VeritasTableRangeHelper.applyFill(nil, to: &$0, range: range) } }
                ForEach(DocsSwatch.allCases) { swatch in
                    Button(swatch.rawValue.capitalized) {
                        change { VeritasTableRangeHelper.applyFill(swatch.fill, to: &$0, range: range) }
                    }
                }
                Button("Custom…") { showStyle(.cell) }
            } label: { Image(systemName: "drop.fill") }.accessibilityLabel("Cell fill")
            Button { change { VeritasTableRangeHelper.toggleBold(in: &$0, range: range) } } label: { Image(systemName: "bold") }.accessibilityLabel("Bold")
            Button { change { VeritasTableRangeHelper.cycleAlignment(in: &$0, range: range) } } label: { Image(systemName: "text.alignleft") }.accessibilityLabel("Cycle alignment")
        }
    }

    private var tableMenu: some View {
        Menu {
            Button(table.isLocked ? "Unlock Table" : "Lock Table") { perform(.lock) }
            if !table.isLocked {
                Button(table.isAnchored ? "Float Table" : "Follow Text") { perform(.placement) }
                ForEach([TextFlowWrapMode.wrapSquare, .breakText, .inFront], id: \.self) { mode in
                    Button {
                        change { $0.textWrapMode = mode }
                    } label: {
                        Label(mode == .wrapSquare ? "Wrap Text" : mode == .breakText ? "Break Text" : "In Front",
                              systemImage: mode == table.textWrapMode ? "checkmark" : "text.alignleft")
                    }
                }
                Button("Duplicate Table") { perform(.duplicate) }
                if let convertTable {
                    Button("Convert Table to Collection…") { if valid(table, selection) { convertTable(table) } }
                }
                Button("Delete Table", role: .destructive) {
                    confirm("Delete table?", "\(table.rows) rows, \(table.columns) columns and all contents.") {
                        perform(.remove)
                    }
                }
            }
        } label: { Label(table.isLocked ? "Locked" : "Table", systemImage: "tablecells") }
    }

    private var clipboard: some View {
        Menu {
            Button("Copy Values") { _ = VeritasTableRangeHelper.copyTSV(from: table, range: range) }
            Button("Copy Formulas") { _ = VeritasTableRangeHelper.copyTSV(from: table, range: range, formulas: true) }
                .disabled(!table.cells.contains { $0.isFormula == true && range.contains(row: $0.row, col: $0.col) })
            if !table.isLocked {
                Button(range.isRectangle ? "Paste Cells" : "Paste requires a rectangle") {
                    change(keep: false) { VeritasTableRangeHelper.pasteClipboard(into: &$0, startingAt: range) }
                }.disabled(!range.isRectangle)
                Button("Clear Cell Formatting") {
                    confirm("Clear formatting?", "\(range.cellCount) cells. Contents will stay.") {
                        change { $0.clearFormatting { range.contains(row: $0, col: $1) } }
                    }
                }
                Button("Clear Contents", role: .destructive) {
                    confirm("Clear contents?", "\(range.cellCount) cells. Formatting will stay.") {
                        change(keep: false) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
                    }
                }
            }
        } label: { Label("Clipboard", systemImage: "doc.on.clipboard") }
    }

    private func axisPicker(rows: Bool) -> some View {
        Menu(rows ? "Select Row" : "Select Column") {
            ForEach(0..<(rows ? table.rows : table.columns), id: \.self) { i in
                Button(rows ? "Row \(i + 1)" : "Column " + String(TableAddress(0, i).name.dropLast())) {
                    perform(.select(rows ? .axis(table, row: i) : .axis(table, column: i)))
                }
            }
        }
    }

    private func axisMenu(rows: Bool) -> some View {
        let indices = range.isArbitrarySet ? (rows ? range.selectedRows : range.selectedColumns)
                                           : Array(rows ? range.rowRange : range.colRange)
        let count = rows ? table.rows : table.columns
        let first = indices.first ?? 0
        let last = indices.last ?? first
        let name = rows ? "Row" : "Column"
        return Menu(name) {
            Button(rows ? "Insert Row Above" : "Insert Column Left") { insert(rows, first) }
            Button(rows ? "Insert Row Below" : "Insert Column Right") { insert(rows, last + 1) }
            if indices.count == 1 {
                Button(rows ? "Move Row Up" : "Move Column Left") { move(rows, first, first - 1) }
                    .disabled(first == 0)
                Button(rows ? "Move Row Down" : "Move Column Right") { move(rows, first, first + 1) }
                    .disabled(first == count - 1)
            }
            if !rows {
                Button("Reset Column Width") { change { $0.resetColumnWidth(first) } }
                    .disabled(indices.count != 1)
                Button("Equalize All Columns") { change { $0.equalizeColumns() } }
            }
            let targets = selection == nil ? (rows ? VeritasTableCellRange.axis(table, row: count - 1)
                                                   : .axis(table, column: count - 1)) : range
            let total = selection == nil ? 1 : indices.count
            Button(selection == nil ? "Delete Last \(name)" : "Delete \(name)s (\(total))", role: .destructive) {
                confirm("Delete \(total) \(name.lowercased())\(total == 1 ? "" : "s")?",
                        "This removes entire \(name.lowercased())s including cells outside the selection.") {
                    change(keep: false) { grid in
                        if rows { VeritasTableRangeHelper.deleteSelectedRows(in: &grid, range: targets) }
                        else { VeritasTableRangeHelper.deleteSelectedColumns(in: &grid, range: targets) }
                    }
                }
            }.disabled(total >= count)
        }
    }

    private func insert(_ rows: Bool, _ index: Int) {
        change(keep: false) { grid in
            if rows { grid.insertRow(at: index) } else { grid.insertColumn(at: index) }
        }
    }

    private func move(_ rows: Bool, _ from: Int, _ to: Int) {
        change(keep: false) { grid in
            if rows { grid.moveRow(from: from, to: to) } else { grid.moveColumn(from: from, to: to) }
        }
    }

    private var sortMenu: some View {
        Menu("Sort") {
            if range.colRange.count != 1 || !range.isRectangle {
                Text("Select a single column or cell.")
            } else if table.rows <= (table.hasHeaderRow ? 2 : 1) {
                Text("At least two data rows required.")
            } else {
                if !table.hasHeaderRow { Section("All Rows") { sortActions(false) } }
                if table.rows > 2 { Section("Keep First Row Fixed") { sortActions(true) } }
            }
        }
    }

    private func sortActions(_ keep: Bool) -> some View {
        ForEach([true, false], id: \.self) { ascending in
            Button(ascending ? "Ascending" : "Descending") {
                pending = DocsPendingAction(title: "Sort \(table.rows - (keep ? 1 : 0)) rows?",
                    message: "Entire rows move together. A totals row may change position.",
                    destructive: false) {
                    change(keep: false) {
                        $0.sortRows(byColumn: range.colRange.lowerBound, ascending: ascending, keepingFirstRow: keep)
                    }
                }
            }
        }
    }

    private var calculationMenu: some View {
        Menu {
            Button("Calculate Selection") {
                let calc = TableCalculation(table)
                let cells = table.cells.filter { range.contains(row: $0.row, col: $0.col) }
                let values = cells.map { calc.value(at: TableAddress($0.row, $0.col)) }
                summary = DocsSummary(title: label, values: TableSelectionSummary(evaluated: values))
            }
            if range.cellCount == 1 {
                Section("From Here") {
                    if range.rowRange.lowerBound > 0 { direction("Above", .above) }
                    if range.rowRange.upperBound + 1 < table.rows { direction("Below", .below) }
                    if range.colRange.lowerBound > 0 { direction("Left", .left) }
                    if range.colRange.upperBound + 1 < table.columns { direction("Right", .right) }
                }
            }
        } label: { Label("Calculate", systemImage: "sum") }
    }

    private func direction(_ title: String, _ direction: VeritasTableObject.Direction) -> some View {
        Button(title) {
            summary = DocsSummary(title: "\(title) · \(label)",
                values: table.summary(fromRow: range.rowRange.lowerBound, column: range.colRange.lowerBound,
                                      toward: direction))
        }
    }

    private func confirm(_ title: String, _ message: String, action: @escaping () -> Void) {
        pending = DocsPendingAction(title: title, message: message, destructive: true, perform: action)
    }

    private func change(keep: Bool = true, _ edit: (inout VeritasTableObject) -> Void) {
        guard !table.isLocked else { return }
        var updated = table
        edit(&updated)
        if updated != table { perform(.update(updated, keepSelection: keep)) }
    }
}

private struct DocsSummaryView: View {
    let snapshot: DocsSummary
    @State private var copied: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let v = snapshot.values
        NavigationStack {
            List {
                Section(copied.map { "Copied · " + $0 } ?? "Tap a value to copy") {
                    result("Count", Decimal(v.count))
                    result("Nonempty", Decimal(v.populated))
                    result("Sum", v.sum)
                    result("Product", v.product)
                    result("Average", v.average)
                    result("Minimum", v.minimum)
                    result("Maximum", v.maximum)
                    result("Median", v.median)
                    result("Mode", v.mode)
                }
            }
            .navigationTitle(snapshot.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func result(_ label: String, _ amount: Decimal?) -> some View {
        let text = amount.flatMap { $0.isNaN ? nil : NSDecimalNumber(decimal: $0).stringValue }
        return Button {
            guard let text else { return }
            UIPasteboard.general.string = text
            copied = label
            UIAccessibility.post(notification: .announcement, argument: "\(label) copied")
        } label: {
            LabeledContent(label, value: text ?? "—").monospacedDigit()
        }.disabled(text == nil)
    }
}

/// Outside the grid so selection never intercepts a text caret or a divider.
/// For dense grids the scope menu offers every address without tiny overlapping targets.
struct DocsTableGutters: View {
    let table: VeritasTableObject
    let width: CGFloat
    let height: CGFloat
    let tint: Color
    let select: (VeritasTableCellRange) -> Void

    var body: some View {
        let layout = table.columnLayout(width: width)
        let step = height / CGFloat(max(1, table.rows))
        ZStack(alignment: .topLeading) {
            if step >= 28 {
                ForEach(0..<table.rows, id: \.self) { i in
                    chip("\(i + 1)", name: "Row") { select(.axis(table, row: i)) }
                        .position(x: -15, y: step * (CGFloat(i) + 0.5))
                }
            }
            ForEach(0..<table.columns, id: \.self) { i in
                if layout.width(i) >= 28 {
                    chip(String(TableAddress(0, i).name.dropLast()), name: "Column") {
                        select(.axis(table, column: i))
                    }.position(x: layout.center(i), y: -37)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func chip(_ title: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption2.bold()).minimumScaleFactor(0.6)
                .frame(width: 26, height: 26)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).foregroundStyle(tint).accessibilityLabel("Select \(name) \(title)")
    }
}
