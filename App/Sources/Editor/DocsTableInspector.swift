import SwiftUI
import UIKit
import DocumentModel

/// A table command and the selection that should follow it form one pane edit.
struct DocsTableEdit {
    enum Operation: Equatable { case insert(before: Bool), move(backward: Bool), delete }
    let table: VeritasTableObject
    let selection: VeritasTableCellRange

    static func run(_ operation: Operation, rows: Bool, table: VeritasTableObject,
                    range: VeritasTableCellRange) -> Self? {
        guard !table.isLocked, range.fits(table) else { return nil }
        let indices = range.axisIndices(rows)
        let count = rows ? table.rows : table.columns
        guard let first = indices.first, let last = indices.last else { return nil }
        var grid = table
        var target = range
        switch operation {
        case .insert(let before):
            let index = before ? first : last + 1
            if rows { grid.insertRow(at: index) } else { grid.insertColumn(at: index, preserveWidthPerCol: false) }
            target = .init(tableID: table.id, anchorRow: rows ? index : range.rowRange.lowerBound,
                           anchorCol: rows ? range.colRange.lowerBound : index)
        case .delete:
            guard indices.count < count else { return nil }
            if rows { VeritasTableRangeHelper.deleteSelectedRows(in: &grid, range: range) }
            else {
                VeritasTableRangeHelper.deleteSelectedColumns(in: &grid, range: range)
                grid.rect.width = table.rect.width
            }
            target = .init(tableID: table.id, anchorRow: min(range.rowRange.lowerBound, grid.rows - 1),
                           anchorCol: min(range.colRange.lowerBound, grid.columns - 1))
        case .move(let backward):
            guard backward ? first > 0 : last + 1 < count else { return nil }
            let delta = backward ? -1 : 1
            // Move the leading edge first so adjacent members retain their order.
            for index in backward ? indices : Array(indices.reversed()) {
                if rows { grid.moveRow(from: index, to: index + delta) }
                else { grid.moveColumn(from: index, to: index + delta) }
            }
            let dr = rows ? delta : 0, dc = rows ? 0 : delta
            if let cells = range.customCells {
                let moved = Set(cells.map { VeritasTableCellCoord(row: $0.row + dr, col: $0.col + dc) })
                guard let anchor = moved.min() else { return nil }
                target = .init(tableID: table.id, anchorRow: anchor.row, anchorCol: anchor.col, customCells: moved)
            } else {
                target = .init(tableID: table.id, anchorRow: range.anchorRow + dr, anchorCol: range.anchorCol + dc,
                               extentRow: range.extentRow + dr, extentCol: range.extentCol + dc)
            }
        }
        guard target.fits(grid) else { return nil }
        return Self(table: grid, selection: target)
    }
}

extension VeritasTableCellRange {
    func axisIndices(_ rows: Bool) -> [Int] {
        if isArbitrarySet { return rows ? selectedRows : selectedColumns }
        return Array(rows ? rowRange : colRange)
    }
}

private struct DocsInspectorDimming: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1.0 : 0.36)
    }
}

struct DocsTableInspector: View {
    enum Panel: String {
        case content = "Add Content", links = "Link to Page"
        case edit = "Edit Table", select = "Select Cells", format = "Format"
        case actions = "Actions", sort = "Sort", header = "Header", dimensions = "Table Style"
    }

    let table: VeritasTableObject
    let range: VeritasTableCellRange
    let mode: DocsPickMode
    let paneWidth: CGFloat
    let darkPaper: Bool
    let invert: Bool
    let pages: [DocsCellPages.Entry]
    let valid: (VeritasTableObject, VeritasTableCellRange?) -> Bool
    let perform: (DocsTableAction) -> Void
    let additional: () -> AnyView
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var panel: Panel?
    @State private var warning: Warning?
    @State private var fixedFirst = false

    private struct Warning: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let destructive: Bool
        let apply: () -> Void
    }

    nonisolated static func sideBySide(width: CGFloat, accessible: Bool) -> Bool { width >= 708 && !accessible }
    nonisolated static func showsShortcutHints(width: CGFloat, accessible: Bool) -> Bool { !accessible && width >= 300 }
    nonisolated static func canMove(indices: [Int], count: Int, backward: Bool) -> Bool {
        guard count > 0, let first = indices.first, let last = indices.last else { return false }
        return backward ? first > 0 : last + 1 < count
    }
    nonisolated static func cellCountLabel(_ count: Int) -> String {
        count == 1 ? "1 cell" : "\(count) cells"
    }
    nonisolated static func commandColumns(width: CGFloat, size: DynamicTypeSize) -> Int {
        if size.isAccessibilitySize { return 1 }
        return size >= .xxLarge || width < 290 ? 2 : 3
    }

    private var wide: Bool { Self.sideBySide(width: paneWidth, accessible: typeSize.isAccessibilitySize) }
    private var current: Bool { !table.isLocked && range.fits(table) && valid(table, range) }
    private var motion: Animation? { reduce ? nil : .easeInOut(duration: 0.18) }
    private var detailWidth: CGFloat { min(330, max(250, paneWidth - 44)) }
    private var styleOpen: Bool { panel == .format || panel == .header || panel == .dimensions }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if wide || panel == nil {
                card(width: min(308, detailWidth)) { main }
                    .disabled(styleOpen || !current)
            }
            if let panel {
                detail(panel)
                    .id(panel)
                    .transition(reduce ? .identity : .scale(scale: 0.96, anchor: .leading).combined(with: .opacity))
            }
        }
        .animation(motion, value: panel)
        .buttonStyle(.plain).font(.subheadline)
        .presentationBackground(.clear)
        .onChange(of: current) { _, isCurrent in
            if !isCurrent { warning = nil }
        }
        .alert(warning?.title ?? "", isPresented: Binding(get: { warning != nil }, set: {
            if !$0 { warning = nil }
        }), presenting: warning) { item in
            Button(DocsStrings.label(item.destructive ? "Confirm" : "Sort"),
                   role: item.destructive ? .destructive : nil,
                   action: item.apply)
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func card<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 3) { content() }.fixedSize(horizontal: false, vertical: true)
            ScrollView { VStack(spacing: 3) { content() } }
        }
        .padding(9).frame(width: width).frame(maxHeight: 550)
        .modifier(DocsToolSurface())
    }

    @ViewBuilder private func detail(_ page: Panel) -> some View {
        if page == .format || page == .header || page == .dimensions {
            DocsTableFormat(request: DocsStyleRequest(tab: page == .format ? .cell : .table,
                                                      table: table, selection: range),
                            headersOnly: page == .header, embedded: true, darkPaper: darkPaper, invert: invert,
                            pageTitles: DocsTableFormat.pageTitleMap(from: pages),
                            valid: valid, cancel: { panel = page == .dimensions ? .edit : nil }) { result in
                send(.update(result, keepSelection: true))
            }
            .frame(width: detailWidth)
        } else {
            card(width: detailWidth) {
                HStack {
                    Button { panel = nil } label: {
                        Image(systemName: "chevron.backward").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(DocsStrings.label("Back"))
                    Text(DocsStrings.label(page.rawValue)).bold()
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.85)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(DocsStrings.label("Close"))
                }.padding(.horizontal, 4)
                Divider()
                switch page {
                case .content: contentChoices
                case .links:
                    if pages.isEmpty { Text(DocsStrings.label("No pages in this document")).foregroundStyle(.secondary).padding() }
                    ForEach(pages) { page in
                        row(page.title, "doc.text") { send(.linkPage(page.id)) }
                            .disabled(page.id == first.docsPageID)
                    }
                case .edit: structure
                case .actions: actions
                case .sort: sort
                case .select: select
                case .format, .header, .dimensions: EmptyView()
                }
            }.disabled(!current)
        }
    }

    private func tile(_ title: String, _ icon: String, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let direction = typeSize.isAccessibilitySize
                ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 6))
            direction {
                Image(systemName: icon).font(.body.weight(.medium))
                Text(title).font(.caption2.weight(.medium)).multilineTextAlignment(.center)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 48 : 68)
        }
        .buttonStyle(DocsToolKey(selected: active))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func row(_ name: String, _ icon: String, detail: Panel? = nil, destructive: Bool = false,
                     centered: Bool = false, action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            HStack(spacing: 10) {
                if centered { Spacer(minLength: 0) }
                Image(systemName: icon).frame(width: 20)
                Text(name)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if detail != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, 9).frame(minHeight: 44)
            .background(Color.secondary.opacity(centered || (detail != nil && panel == detail) ? 0.12 : 0),
                        in: RoundedRectangle(cornerRadius: 9))
            .modifier(DocsInspectorDimming())
            .contentShape(Rectangle())
        }
    }

    private var main: some View {
        Group {
            let count = Self.commandColumns(width: min(308, detailWidth), size: typeSize)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: count), spacing: 4) {
                tile("Edit Table", "tablecells", active: panel == .edit) { panel = .edit }
                tile("Select Cells", "rectangle.dashed", active: panel == .select || mode != .normal) { panel = .select }
                tile("Format", "textformat", active: panel == .format) { panel = .format }
            }
            row(DocsStrings.label("Add Content"), "plus.circle", centered: true) { panel = .content }.disabled(range.cellCount != 1)
            if range.cellCount == 1 && first.docsPageID != nil {
                row(DocsStrings.label("Open Page"), "doc.text", centered: true) { send(.edit) }
            } else {
                row(DocsStrings.label("Insert Formula"), "function", centered: true) { send(.formula(first)) }
                    .disabled(range.cellCount != 1)
            }
            Divider().padding(.vertical, 4)
            row(DocsStrings.label("Actions"), "command", detail: .actions) { panel = .actions }
            row(DocsStrings.label("Sort"), "arrow.up.arrow.down.circle", detail: .sort) { panel = .sort }
            row(DocsStrings.label("Header"), "rectangle.topthird.inset.filled", detail: .header) { panel = .header }
            Divider().padding(.vertical, 4)
            row(DocsStrings.label("Reset Column Size"), "arrow.left.and.right") {
                update { $0.resetColumnWidth(range.colRange.lowerBound) }
            }.disabled(range.colRange.count != 1 || table.columnWidths == nil)
            row(DocsStrings.label("Clear Cell Style"), "eraser") {
                confirm("Clear style on \(Self.cellCountLabel(range.cellCount))?", DocsStrings.label("Values and formulas stay in place.")) {
                    update { $0.clearFormatting { range.contains(row: $0, col: $1) } }
                }
            }
            .accessibilityHint(DocsStrings.label("Values and formulas stay in place."))
            row("Clear Cell Contents", "delete.left", destructive: true) {
                clear(cut: false)
            }
            .accessibilityHint("Keeps the table structure and formatting.")
            Divider().padding(.vertical, 4)
            row("Delete Table", "trash", destructive: true) {
                confirm("Delete table?", table.docsRemovalMessage) { send(.remove) }
            }
            .accessibilityHint(DocsStrings.label("Removes the entire table. You can undo this."))
        }
    }

    @ViewBuilder private var select: some View {
        let columns = Self.commandColumns(width: detailWidth, size: typeSize)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            tile(DocsStrings.label("Cell"), "rectangle", active: mode == .cells) { send(.mode(mode == .cells ? .normal : .cells)) }
            tile(DocsStrings.label("Column"), "rectangle.split.2x1") { send(.select(.axis(table, column: range.colRange.lowerBound))) }
            tile(DocsStrings.label("Row"), "rectangle.split.1x2") { send(.select(.axis(table, row: range.rowRange.lowerBound))) }
        }
        row(DocsStrings.label(mode == .range ? "Finish Selecting Range" : "Select Range"), "rectangle.dashed") {
            send(.mode(mode == .range ? .normal : .range))
        }
    }

    private var first: VeritasTableCell {
        table.cell(row: range.rowRange.lowerBound, col: range.colRange.lowerBound)
    }

    @ViewBuilder private var contentChoices: some View {
        if first.docsPageID != nil {
            row(DocsStrings.label("Open Page"), "doc.text") { send(.edit) }
            row(DocsStrings.label("Remove from Cell"), "link.badge.minus", destructive: true) { clear(cut: false) }
        } else {
            row(DocsStrings.label("Text"), "textformat") { send(.edit) }
            row(DocsStrings.label("Page"), "doc.badge.plus") { send(.createPage) }
                .disabled(first.isFormula == true || first.spreadsheetFormula != nil)
            if first.isFormula == true || first.spreadsheetFormula != nil {
                Text(DocsStrings.label("Clear the formula before creating a page.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        row(DocsStrings.label("Link to Page"), "link", detail: .links) { panel = .links }
    }

    private var actions: some View {
        Group {
            row(DocsStrings.label("Cut"), "scissors") { clear(cut: true) }.keyboardShortcut("x")
            row(DocsStrings.label("Copy"), "doc.on.doc") { copy(formulas: true) }.keyboardShortcut("c")
            row(DocsStrings.label(range.isRectangle ? "Paste" : "Paste requires a rectangle"), "doc.on.clipboard") {
                send(.paste)
            }.keyboardShortcut("v").disabled(!range.isRectangle)
            Divider()
            row(DocsStrings.label("Copy Values"), "number") { copy(formulas: false) }
            row(DocsStrings.label("Copy Formulas"), "function") { copy(formulas: true) }
                .disabled(!table.cells.contains { $0.isFormula == true && range.contains(row: $0.row, col: $0.col) })
            additional().buttonStyle(.bordered)
        }
    }

    private func copy(formulas: Bool) {
        guard current else { return }
        send(formulas ? .copyCells(cut: false) : .copyValues)
    }

    private func clear(cut: Bool) {
        confirm("\(cut ? "Cut" : "Clear") \(Self.cellCountLabel(range.cellCount))?", "Contents at \(range.docsLabel) will be removed. Formatting stays.") {
            if cut { send(.copyCells(cut: true)); return }
            update(keep: false) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
        }
    }

    @ViewBuilder private var sort: some View {
        if range.colRange.count != 1 || !range.isRectangle {
            Text(DocsStrings.label("Select a single column or cell."))
        } else {
            Toggle(DocsStrings.label("Keep First Row Fixed"), isOn: Binding(get: { table.hasHeaderRow || fixedFirst },
                                                        set: { fixedFirst = $0 }))
                .disabled(table.hasHeaderRow).padding(8)
            ForEach([true, false], id: \.self) { ascending in
                let keep = table.hasHeaderRow || fixedFirst
                let count = table.rows - (keep ? 1 : 0)
                row(DocsStrings.label(ascending ? "Sort Ascending (1, 2, 3…)" : "Sort Descending (3, 2, 1…)"),
                    ascending ? "arrow.up" : "arrow.down") {
                    confirm("Sort \(count) rows?", "Entire rows move together. A totals row may change position.", destructive: false) {
                        update(keep: false) {
                            $0.sortRows(byColumn: range.colRange.lowerBound, ascending: ascending, keepingFirstRow: keep)
                        }
                    }
                }.disabled(count < 2)
            }
        }
    }

    private var structure: some View {
        VStack(spacing: 2) {
            Text("\(table.rows) × \(table.columns)  ·  \(range.docsLabel)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(table.rows) × \(table.columns), \(range.docsLabel)")
            insertAxis(true)
            insertAxis(false)
            Divider()
            moveAxis(true, backward: true)
            moveAxis(true, backward: false)
            moveAxis(false, backward: true)
            moveAxis(false, backward: false)
            Divider()
            deleteAxis(true)
            deleteAxis(false)
            row(DocsStrings.label("Column Width & Table Style"), "slider.horizontal.3") { panel = .dimensions }
        }
    }

    private func insertAxis(_ rows: Bool) -> some View {
        let showHints = Self.showsShortcutHints(width: detailWidth, accessible: typeSize.isAccessibilitySize)
        return HStack(spacing: 2) {
            row(DocsStrings.label(rows ? "Insert Row" : "Insert Column"), rows ? "rectangle.split.1x2" : "rectangle.split.2x1") {
                run(.insert(before: false), rows)
            }
            .keyboardShortcut(.return, modifiers: rows ? .command : [.command, .shift])
            if showHints {
                Text(rows ? "⌘↩" : "⇧⌘↩").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Button { run(.insert(before: true), rows) } label: {
                Image(systemName: rows ? "arrow.up.to.line" : "arrow.left.to.line")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel(DocsStrings.label(rows ? "Insert Row Above" : "Insert Column Left"))
        }
    }

    private func moveAxis(_ rows: Bool, backward: Bool) -> some View {
        let showHints = Self.showsShortcutHints(width: detailWidth, accessible: typeSize.isAccessibilitySize)
        let indices = range.axisIndices(rows)
        let count = rows ? table.rows : table.columns
        let direction = rows ? (backward ? "Up" : "Down") : (backward ? "Left" : "Right")
        let arrow: KeyEquivalent = rows ? (backward ? .upArrow : .downArrow) : (backward ? .leftArrow : .rightArrow)
        let name = rows ? "Row" : "Column"
        let label = "Move " + name + (indices.count == 1 ? "" : "s") + " " + direction
        return HStack {
            row(label, "arrow." + direction.lowercased()) { run(.move(backward: backward), rows) }
                .keyboardShortcut(arrow, modifiers: [.option, .command])
            if showHints {
                Text("⌥⌘" + (rows ? (backward ? "↑" : "↓") : (backward ? "←" : "→")))
                    .font(.caption).foregroundStyle(.secondary).padding(.trailing, 8).accessibilityHidden(true)
            }
        }
        .disabled(!Self.canMove(indices: indices, count: count, backward: backward))
    }

    private func deleteAxis(_ rows: Bool) -> some View {
        let total = range.axisIndices(rows).count
        let name = rows ? "Row" : "Column"
        let title = "Delete " + name + (total == 1 ? "" : "s") + " (\(total))"
        return row(title, "trash", destructive: true) {
            let message = "This removes entire " + name.lowercased() + "s, including cells outside the selection. References may become invalid."
            confirm(title + "?", message) { run(.delete, rows) }
        }
        .disabled(total >= (rows ? table.rows : table.columns))
    }

    private func run(_ op: DocsTableEdit.Operation, _ rows: Bool) {
        guard current, let result = DocsTableEdit.run(op, rows: rows, table: table, range: range) else { return }
        perform(.structure(result))
        UIAccessibility.post(notification: .announcement, argument: result.selection.docsLabel)
    }

    private func confirm(_ title: String, _ message: String, destructive: Bool = true, action: @escaping () -> Void) {
        warning = Warning(title: title, message: message, destructive: destructive) {
            guard current else { return }
            action()
        }
    }

    private func update(keep: Bool = true, _ edit: (inout VeritasTableObject) -> Void) {
        guard current else { return }
        var next = table
        edit(&next)
        if next != table { send(.update(next, keepSelection: keep)) }
    }

    private func send(_ action: DocsTableAction) {
        guard current else { return }
        dismiss()
        perform(action)
    }
}
