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
    case createPage, linkPage(UUID), paste, copyCells(cut: Bool), copyValues
    case mode(DocsPickMode)
    case select(VeritasTableCellRange?, modify: Bool = false)
    case formula(VeritasTableCell), placement, duplicate, lock, remove, close
    case update(VeritasTableObject, keepSelection: Bool)
    case structure(DocsTableEdit)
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
    let table: VeritasTableObject
    let selection: VeritasTableCellRange?
    let title: String
    let message: String
    let destructive: Bool
    let perform: () -> Void
}

private struct DocsPendingTarget: Equatable {
    let table: VeritasTableObject
    let selection: VeritasTableCellRange?
    let current: Bool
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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(Color.primary)
            .background(Color.secondary.opacity(configuration.isPressed ? 0.16 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
    }
}

extension VeritasTableObject {
    var docsRemovalMessage: String {
        "Remove the whole table (\(rows) rows, \(columns) columns) and its contents? You can undo this."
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
    var paneWidth: CGFloat = 320
    var darkPaper = false
    var invert = false
    var pages: [DocsCellPages.Entry] = []
    @Environment(\.dismiss) private var dismiss
    private var mode: DocsPickMode { modifying ? .cells : (pickingRange ? .range : .normal) }
    let valid: (VeritasTableObject, VeritasTableCellRange?) -> Bool
    let perform: (DocsTableAction) -> Void
    @Environment(\.convertTable) private var convertTable
    @State private var style: DocsStyleRequest?
    @State private var summary: DocsSummary?
    @State private var pending: DocsPendingAction?

    nonisolated static func selectionMaxWidth(paneWidth: CGFloat) -> CGFloat {
        paneWidth < 390 ? 126 : 178
    }

    nonisolated static func showsStripStyleButton(modern: Bool, mode: DocsPickMode, selectionCount: Int?) -> Bool {
        // Single-cell modern editing already exposes Aa calling showStyle(.cell).
        !(modern && mode == .normal && selectionCount == 1)
    }

    nonisolated static func showsStripWriteBelowButton(selectionCount: Int?) -> Bool {
        // Keep Write Below in the Selection menu always; show it on the strip only at table scope.
        selectionCount == nil
    }

    nonisolated static func acceptsPending(
        expectedTable: VeritasTableObject,
        expectedSelection: VeritasTableCellRange?,
        liveTable: VeritasTableObject,
        liveSelection: VeritasTableCellRange?,
        isValid: Bool
    ) -> Bool {
        !liveTable.isLocked &&
            isValid &&
            expectedTable == liveTable &&
            expectedSelection == liveSelection &&
            (liveSelection ?? .axis(liveTable)).fits(liveTable)
    }

    private var range: VeritasTableCellRange { selection ?? .axis(table) }
    private var stripCurrent: Bool { !table.isLocked && range.fits(table) && valid(table, selection) }
    private var pendingTarget: DocsPendingTarget {
        DocsPendingTarget(table: table, selection: selection, current: stripCurrent)
    }
    private var label: String {
        if let selection { return selection.docsLabel }
        if mode != .normal { return "0 cells" }
        return "Table · \(table.rows) × \(table.columns)"
    }

    private var strip: some View {
        HStack(spacing: 6) {
            Menu {
                Button(DocsStrings.label("Select Table")) { perform(.select(nil)) }
                if canSelectBlock && table.isAnchored && !table.isLocked {
                    Button(DocsStrings.label("Select Block")) { perform(.block) }
                }
                if !table.isLocked {
                    Button(DocsStrings.label("All Cells")) { perform(.select(.axis(table))) }
                    axisPicker(rows: true)
                    axisPicker(rows: false)
                    if modern {
                        modeButtons
                        if table.isAnchored { Button(DocsStrings.label("Write Below")) { perform(.writeBelow) } }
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
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("Selection, \(label), \(selection?.cellCount ?? (mode == .normal ? range.cellCount : 0)) cells")
            .accessibilityValue(table.isLocked ? DocsStrings.label("Locked") : (pickingRange ? "Select Range" : (modifying ? DocsStrings.label("Select Cells") : DocsStrings.label("Unlocked"))))
            .frame(maxWidth: Self.selectionMaxWidth(paneWidth: paneWidth))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if modern && !table.isLocked {
                        if mode == .normal && selection?.cellCount == 1 {
                            Button { showStyle(.cell) } label: { Text("Aa").font(.body.weight(.medium)) }
                                .accessibilityLabel(DocsStrings.label("Cell formatting"))
                            Menu {
                                Button(DocsStrings.label("Insert Row")) { insert(true, range.rowRange.upperBound + 1) }
                                Button(DocsStrings.label("Insert Column")) { insert(false, range.colRange.upperBound + 1) }
                            } label: { Image(systemName: "tablecells.badge.ellipsis") }
                            .accessibilityLabel(DocsStrings.label("Insert row or column"))
                            if rangeCell.docsPageID == nil { formulaButton }
                            Button { perform(.edit) } label: { Image(systemName: rangeCell.docsPageID == nil ? "square.and.pencil" : "doc.text") }
                                .accessibilityLabel(DocsStrings.label(rangeCell.docsPageID == nil ? "Edit cell" : "Open page"))
                            Divider().frame(height: 22).opacity(0.6)
                        }
                        modeButtons
                    }
                    if !table.isLocked && (selection != nil || mode == .normal) {
                        if selection != nil { LazyTypeErasedNode { cellTools } }
                        if modern || selection != nil { Divider().frame(height: 22).opacity(0.6) }
                        if Self.showsStripStyleButton(modern: modern, mode: mode, selectionCount: selection?.cellCount) {
                            Button { showStyle(selection == nil ? .table : .cell) } label: {
                                Label(DocsStrings.label("Style"), systemImage: "paintbrush")
                            }
                        }
                        Button(DocsStrings.label("Format"), systemImage: "number") { showStyle(.format) }
                    }
                    if selection != nil || mode == .normal {
                        calculationMenu
                        clipboard
                        if !table.isLocked {
                            axisMenu(rows: true)
                            axisMenu(rows: false)
                            if selection != nil { sortMenu }
                            if modern {
                                Divider().frame(height: 22).opacity(0.6)
                                Button(DocsStrings.label("Add Row"), systemImage: "plus") { insert(true, table.rows) }
                                Button(DocsStrings.label("Add Column"), systemImage: "plus") { insert(false, table.columns) }
                                if table.isAnchored && Self.showsStripWriteBelowButton(selectionCount: selection?.cellCount) {
                                    Button(DocsStrings.label("Write Below")) { perform(.writeBelow) }
                                }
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
            // Destructive table actions must stay reachable even when the
            // horizontal strip is scrolled or the pane is narrow.
            if modern && !table.isLocked {
                Button(role: .destructive, action: requestTableRemoval) {
                    Image(systemName: "trash").foregroundStyle(.red)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(DocsStrings.label("Delete Table"))
            }
            Button { perform(modern && mode != .normal ? .mode(.normal) : .close) } label: {
                Image(systemName: "checkmark").bold().frame(width: 34, height: 34)
                    .foregroundStyle(modern ? Color.white : Color.accentColor)
                    .background(modern ? Color.cyan : Color.clear, in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(DocsStrings.label(mode == .normal ? "Finish table editing" : "Done selecting"))
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    var body: some View {
        Group {
            if popup, let selection {
                DocsTableInspector(table: table, range: selection, mode: mode, paneWidth: paneWidth,
                                   darkPaper: darkPaper, invert: invert, pages: pages, valid: valid, perform: perform) {
                    AnyView(HStack { calculationMenu; tableMenu })
                }
            } else { strip }
        }
        .popover(item: $style) { request in
            if modern {
                DocsTableFormat(request: request, darkPaper: darkPaper, invert: invert,
                                pageTitles: DocsTableFormat.pageTitleMap(from: pages),
                                valid: valid, cancel: { style = nil }) { result in
                    guard request.accepts(table, selection: selection), valid(request.table, request.selection) else { return }
                    style = nil
                    perform(.update(result, keepSelection: true))
                }
                .frame(idealWidth: 330, maxWidth: 360)
                .presentationCompactAdaptation(.popover)
            } else {
                TableAppearanceSheet(table: request.table, range: request.selection ?? .axis(request.table),
                                     docsTab: request.tab, valid: { valid($0, request.selection) }) { result in
                    guard request.accepts(table, selection: selection), valid(request.table, request.selection) else { return }
                    perform(.update(result, keepSelection: true))
                }
                .frame(idealWidth: 390, idealHeight: 630)
                .presentationCompactAdaptation(.sheet)
            }
        }
        .popover(item: $summary) { snapshot in
            DocsSummaryView(snapshot: snapshot)
                .frame(idealWidth: 330, idealHeight: 536)
                .presentationCompactAdaptation(.sheet)
        }
        .alert(pending?.title ?? "", isPresented: Binding(get: { pending != nil },
               set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button(DocsStrings.label(item.destructive ? "Confirm" : "Sort"),
                   role: item.destructive ? .destructive : nil) {
                guard Self.acceptsPending(
                    expectedTable: item.table,
                    expectedSelection: item.selection,
                    liveTable: table,
                    liveSelection: selection,
                    isValid: valid(table, selection) && valid(item.table, item.selection)
                ) else {
                    pending = nil
                    return
                }
                item.perform()
            }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        } message: { Text($0.message) }
        .onChange(of: pendingTarget) { _, next in
            guard let item = pending else { return }
            if !next.current || item.table != next.table || item.selection != next.selection {
                pending = nil
            }
        }
    }

    private func send(_ action: DocsTableAction) {
        if popup { dismiss() }
        perform(action)
    }

    @ViewBuilder private var modeButtons: some View {
        Button(DocsStrings.label("Select Range"), systemImage: mode == .range ? "checkmark.rectangle" : "rectangle.dashed") {
            send(.mode(.range))
        }.accessibilityAddTraits(mode == .range ? .isSelected : [])
            .background(mode == .range ? Color.cyan.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        if !popup {
            Button(DocsStrings.label("Select Cells"), systemImage: mode == .cells ? "checkmark.square.fill" : "square.on.square") {
                send(.mode(.cells))
            }.accessibilityAddTraits(mode == .cells ? .isSelected : [])
                .background(mode == .cells ? Color.cyan.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        if mode != .normal {
            Button(DocsStrings.label("Clear Selection")) { perform(.clearPick) }.disabled(selection == nil)
            Button(DocsStrings.label("Done")) { perform(.mode(.normal)) }
        }
    }

    private func showStyle(_ tab: DocsStyleTab) {
        style = DocsStyleRequest(tab: tab, table: table, selection: selection)
    }

    private var rangeCell: VeritasTableCell {
        table.cell(row: range.rowRange.lowerBound, col: range.colRange.lowerBound)
    }

    private var formulaButton: some View {
        Button {
            perform(.formula(table.cell(row: range.rowRange.lowerBound, col: range.colRange.lowerBound)))
        } label: { Text(modern ? "ƒ(x)" : "ƒx").italic().bold() }.accessibilityLabel(DocsStrings.label("Edit formula"))
    }

    private var cellTools: some View {
        Group {
            if range.cellCount == 1 && (!modern || mode != .normal) && rangeCell.docsPageID == nil { formulaButton }
            if !modern {
                Button(modifying ? "Finish Selecting" : "Select Cells", systemImage: modifying ? "checkmark.circle" : "checklist") {
                    perform(.select(range, modify: !modifying))
                }
            }
            Menu {
                Button(DocsStrings.label("Automatic")) { change { VeritasTableRangeHelper.applyFill(nil, to: &$0, range: range) } }
                ForEach(DocsSwatch.allCases) { swatch in
                    Button(swatch.rawValue.capitalized) {
                        change { VeritasTableRangeHelper.applyFill(swatch.fill, to: &$0, range: range) }
                    }
                }
                Button(DocsStrings.label("Custom…")) { showStyle(.cell) }
            } label: { Image(systemName: "drop.fill") }.accessibilityLabel(DocsStrings.label("Cell fill"))
            Button { change { VeritasTableRangeHelper.toggleBold(in: &$0, range: range) } } label: { Image(systemName: "bold") }.accessibilityLabel(DocsStrings.label("Bold"))
            Button { change { VeritasTableRangeHelper.cycleAlignment(in: &$0, range: range) } } label: { Image(systemName: "text.alignleft") }.accessibilityLabel(DocsStrings.label("Cycle alignment"))
        }
    }

    private func requestTableRemoval() {
        guard !table.isLocked, valid(table, selection) else { return }
        confirm("Delete table?", table.docsRemovalMessage) {
            guard valid(table, selection) else { return }
            send(.remove)
        }
    }

    private var tableMenu: some View {
        Menu {
            Button(DocsStrings.label(table.isLocked ? "Unlock Table" : "Lock Table")) { perform(.lock) }
            if !table.isLocked {
                // 8O.2 / G5: Modern Docs tables are margin-bound document blocks.
                // Free-floating and wrap/front placement controls stay strictly in Classic.
                Button(DocsStrings.label("Duplicate Table")) { perform(.duplicate) }
                if let convertTable {
                    Button(DocsStrings.label("Convert Table to Collection…")) { if valid(table, selection) { convertTable(table) } }
                }
                Button(DocsStrings.label("Delete Table"), role: .destructive, action: requestTableRemoval)
            }
        } label: { Label(DocsStrings.label(table.isLocked ? "Locked" : "Table"), systemImage: "tablecells") }
    }

    private var clipboard: some View {
        Menu {
            if modern {
                Button(DocsStrings.label("Copy Cells")) { perform(.copyCells(cut: false)) }
                Button(DocsStrings.label("Copy Values")) { perform(.copyValues) }
            } else {
                Button(DocsStrings.label("Copy Values")) { _ = VeritasTableRangeHelper.copyTSV(from: table, range: range) }
            }
            Button(DocsStrings.label("Copy Formulas")) { perform(.copyCells(cut: false)) }
                .disabled(!table.cells.contains { $0.isFormula == true && range.contains(row: $0.row, col: $0.col) })
            if !table.isLocked {
                Button(range.isRectangle ? "Paste Cells" : "Paste requires a rectangle") {
                    perform(.paste)
                }.disabled(!range.isRectangle)
                Button(DocsStrings.label("Clear Cell Formatting")) {
                    confirm("Clear formatting?", "\(DocsTableInspector.cellCountLabel(range.cellCount)). Contents will stay.") {
                        change { $0.clearFormatting { range.contains(row: $0, col: $1) } }
                    }
                }
                Button(DocsStrings.label("Clear Contents"), role: .destructive) {
                    confirm("Clear contents?", "\(DocsTableInspector.cellCountLabel(range.cellCount)). Formatting will stay.") {
                        change(keep: false) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
                    }
                }
            }
        } label: { Label(DocsStrings.label("Clipboard"), systemImage: "doc.on.clipboard") }
    }

    private func axisPicker(rows: Bool) -> some View {
        Menu(DocsStrings.label(rows ? "Select Row" : "Select Column")) {
            ForEach(0..<(rows ? table.rows : table.columns), id: \.self) { i in
                Button(rows ? "Row \(i + 1)" : "Column " + String(TableAddress(0, i).name.dropLast())) {
                    perform(.select(rows ? .axis(table, row: i) : .axis(table, column: i)))
                }
            }
        }
    }

    private func axisMenu(rows: Bool) -> some View {
        let indices = range.axisIndices(rows)
        let count = rows ? table.rows : table.columns
        let first = indices.first ?? 0
        let last = indices.last ?? first
        let name = rows ? "Row" : "Column"
        return Menu(DocsStrings.label(name)) {
            Button(rows ? "Insert Row Above" : "Insert Column Left") {
                if selection != nil { runStructure(.insert(before: true), rows: rows) }
                else { insert(rows, first) }
            }
            Button(rows ? "Insert Row Below" : "Insert Column Right") {
                if selection != nil { runStructure(.insert(before: false), rows: rows) }
                else { insert(rows, last + 1) }
            }
            if selection != nil && !indices.isEmpty {
                Button(rows ? (indices.count == 1 ? "Move Row Up" : "Move Rows Up")
                            : (indices.count == 1 ? "Move Column Left" : "Move Columns Left")) {
                    runStructure(.move(backward: true), rows: rows)
                }.disabled(first == 0)
                Button(rows ? (indices.count == 1 ? "Move Row Down" : "Move Rows Down")
                            : (indices.count == 1 ? "Move Column Right" : "Move Columns Right")) {
                    runStructure(.move(backward: false), rows: rows)
                }.disabled(last == count - 1)
            }
            if !rows {
                Button(DocsStrings.label("Reset Column Width")) { change { $0.resetColumnWidth(first) } }
                    .disabled(indices.count != 1)
                Button(DocsStrings.label("Equalize All Columns")) { change { $0.equalizeColumns() } }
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

    private func runStructure(_ op: DocsTableEdit.Operation, rows: Bool) {
        guard stripCurrent, let selection, selection.fits(table),
              let result = DocsTableEdit.run(op, rows: rows, table: table, range: selection) else { return }
        perform(.structure(result))
    }

    private func insert(_ rows: Bool, _ index: Int) {
        change(keep: false) { grid in
            if rows { grid.insertRow(at: index) } else { grid.insertColumn(at: index) }
        }
    }

    private var sortMenu: some View {
        Menu(DocsStrings.label("Sort")) {
            if range.colRange.count != 1 || !range.isRectangle {
                Text(DocsStrings.label("Select a single column or cell."))
            } else if table.rows <= (table.hasHeaderRow ? 2 : 1) {
                Text(DocsStrings.label("At least two data rows required."))
            } else {
                if !table.hasHeaderRow { Section(DocsStrings.label("All Rows")) { sortActions(false) } }
                if table.rows > 2 { Section(DocsStrings.label("Keep First Row Fixed")) { sortActions(true) } }
            }
        }
    }

    private func sortActions(_ keep: Bool) -> some View {
        ForEach([true, false], id: \.self) { ascending in
            Button(DocsStrings.label(ascending ? "Ascending" : "Descending")) {
                confirm("Sort \(table.rows - (keep ? 1 : 0)) rows?",
                        "Entire rows move together. A totals row may change position.",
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
            Button(DocsStrings.label("Calculate Selection")) {
                let calc = TableCalculation(table)
                let cells = table.cells.filter { range.contains(row: $0.row, col: $0.col) }
                let values = cells.map { calc.value(at: TableAddress($0.row, $0.col)) }
                summary = DocsSummary(title: label, values: TableSelectionSummary(evaluated: values))
            }
            if range.cellCount == 1 {
                Section(DocsStrings.label("From Here")) {
                    if range.rowRange.lowerBound > 0 { direction("Above", .above) }
                    if range.rowRange.upperBound + 1 < table.rows { direction("Below", .below) }
                    if range.colRange.lowerBound > 0 { direction("Left", .left) }
                    if range.colRange.upperBound + 1 < table.columns { direction("Right", .right) }
                }
            }
            if modern && range.colRange.count == 1 && !table.isLocked {
                let col = range.colRange.lowerBound
                let activeOp = table.docsColumnSummary(forColumn: col)?.operation
                Menu(DocsStrings.label("Column Summary Footer")) {
                    Button {
                        change(keep: true) { $0.setDocsColumnSummary(nil, column: col) }
                    } label: {
                        if activeOp == nil { Label(DocsStrings.label("None"), systemImage: "checkmark") }
                        else { Text(DocsStrings.label("None")) }
                    }
                    ForEach(VeritasTableObject.DocsSummaryOperation.allCases, id: \.rawValue) { op in
                        Button {
                            change(keep: true) { $0.setDocsColumnSummary(op, column: col) }
                        } label: {
                            if activeOp == op { Label(op.label, systemImage: "checkmark") }
                            else { Text(op.label) }
                        }
                    }
                }
            }
        } label: { Label(DocsStrings.label("Calculate"), systemImage: "sum") }
    }

    private func direction(_ title: String, _ direction: VeritasTableObject.Direction) -> some View {
        Button(DocsStrings.label(title)) {
            summary = DocsSummary(title: "\(DocsStrings.label(title)) · \(label)",
                values: table.summary(fromRow: range.rowRange.lowerBound, column: range.colRange.lowerBound,
                                      toward: direction))
        }
    }

    private func confirm(_ title: String, _ message: String, destructive: Bool = true, action: @escaping () -> Void) {
        guard stripCurrent else { return }
        let expectedTable = table
        let expectedSelection = selection
        pending = DocsPendingAction(
            table: expectedTable,
            selection: expectedSelection,
            title: title,
            message: message,
            destructive: destructive
        ) {
            guard Self.acceptsPending(
                expectedTable: expectedTable,
                expectedSelection: expectedSelection,
                liveTable: table,
                liveSelection: selection,
                isValid: valid(expectedTable, expectedSelection)
            ) else { return }
            action()
        }
    }

    private func change(keep: Bool = true, _ edit: (inout VeritasTableObject) -> Void) {
        guard stripCurrent else { return }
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
                Section(copied.map { "Copied · " + $0 } ?? DocsStrings.label("Tap a value to copy")) {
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
            .toolbar { Button(DocsStrings.label("Done")) { dismiss() } }
        }
    }

    private func result(_ label: String, _ amount: Decimal?) -> some View {
        let text = amount.flatMap { $0.isNaN ? nil : NSDecimalNumber(decimal: $0).stringValue }
        let localized = DocsStrings.label(label)
        return Button {
            guard let text else { return }
            UIPasteboard.general.string = text
            copied = localized
            UIAccessibility.post(notification: .announcement, argument: "\(localized) copied")
        } label: {
            LabeledContent(localized, value: text ?? "—").monospacedDigit()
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
