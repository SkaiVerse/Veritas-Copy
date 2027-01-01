import SwiftUI
import UIKit
import Combine
import DocumentModel

/// View coordinates are unscaled stage points. Rails never enter the saved grid.
struct DocsGridLayout {
    static let rail: CGFloat = 32

    /// The coordinate strip is separate from the authored rows. Apply this
    /// only at creation. Existing and resized grids keep their stored bounds.
    static func insertionHeight(rows: Int, classic: Bool) -> Double {
        let count = Double(max(1, rows))
        if classic { return max(72, count * 44) }
        return Double(rail) + count * 40
    }

    static func formulaReferenceAccessibilityLabel(cell: TableAddress, role: String, value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "\(cell.name), \(role), empty" : "\(cell.name), \(role), \(trimmed)"
    }

    static func summaryAccessibilityLabel(columnIndex: Int, operation: String?, formatted: String?) -> String {
        let name = String(TableAddress(0, columnIndex).name.dropLast())
        if let operation, let formatted, !formatted.isEmpty {
            return "Column \(name), \(operation) \(formatted)"
        }
        return "Column \(name), No summary"
    }
    func startingFrame(top: CGFloat, heightLimit: CGFloat) -> CGRect {
        CGRect(x: 0, y: top, width: totalWidth, height: min(totalHeight, heightLimit))
    }

    static let ruleWidth: CGFloat = 0.5

    // Only the first row owns a top edge. The other rows share the previous
    // bottom rule. Keep outer strokes entirely inside the scrolling viewport.
    func rules(row: Int, columnCount: Int) -> Path {
        var path = Path()
        let inset = Self.ruleWidth / 2
        let bottom = rowHeight(row) - (row == edges.count - 2 ? inset : 0)
        if row == 0 {
            path.move(to: CGPoint(x: 0, y: inset))
            path.addLine(to: CGPoint(x: width, y: inset))
        }
        path.move(to: CGPoint(x: 0, y: bottom))
        path.addLine(to: CGPoint(x: width, y: bottom))
        for index in 0...columnCount {
            let x = min(width - inset, max(inset, columns.edge(index)))
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rowHeight(row)))
        }
        return path
    }

    static let footerHeight: CGFloat = 32
    let viewport: CGFloat
    let width: CGFloat
    let columns: TableColumnLayout
    let edges: [CGFloat]
    let showsSummaryFooter: Bool
    var height: CGFloat { edges.last ?? 0 }
    var totalHeight: CGFloat { height + Self.rail + (showsSummaryFooter ? Self.footerHeight : 0) }
    var totalWidth: CGFloat { viewport + Self.rail }

    init(_ table: VeritasTableObject, rect: RectD, available: CGFloat) {
        let n = max(1, table.columns), m = max(1, table.rows)
        showsSummaryFooter = table.hasDocsSummaryFooter
        let window = max(128, min(available, CGFloat(rect.width)))
        viewport = window - Self.rail
        let nominal = max(window - Self.rail, CGFloat(n) * 128)
        // Divider changes move only the adjacent edges, never rescale the grid.
        width = nominal
        let layout = table.columnLayout(width: width)
        columns = layout
        let minimum = max(38, (CGFloat(rect.height) - Self.rail) / CGFloat(m))
        var heights = Array(repeating: minimum, count: m)
        for cell in table.cells where (cell.docsPageID != nil || (!cell.text.isEmpty && cell.isFormula != true)) &&
            heights.indices.contains(cell.row) && (0..<n).contains(cell.col) {
            if cell.docsPageID != nil {
                heights[cell.row] = max(heights[cell.row], 58)
                continue
            }
            let font = cell.docsTypeface(header: table.isHeader(row: cell.row, col: cell.col))
            let usable = max(1, layout.width(cell.col) - 34)
            let text = cell.text.hasSuffix("\n") ? cell.text + " " : cell.text
            let size = (text as NSString).boundingRect(with: CGSize(width: usable, height: .greatestFiniteMagnitude),
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: [.font: font], context: nil)
            heights[cell.row] = max(heights[cell.row], ceil(size.height) + 12)
        }
        edges = heights.reduce(into: [CGFloat.zero]) { values, value in
            values.append((values.last ?? 0) + value)
        }
    }

    func rowHeight(_ r: Int) -> CGFloat { edges[r + 1] - edges[r] }

    func hit(_ point: CGPoint) -> VeritasTableCellCoord {
        var low = 0, high = edges.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if edges[mid] <= point.y { low = mid } else { high = mid }
        }
        return .init(row: low, col: columns.column(at: point.x))
    }

    func visibleRows(top: CGFloat, height: CGFloat, zoom: CGFloat, editing: Int?) -> [Int] {
        let scale = max(0.01, zoom)
        let start = -top / scale - Self.rail
        let end = start + height / scale
        var visible = [Int]()
        if start < self.height && end > 0 {
            let first = max(0, hit(CGPoint(x: 0, y: start)).row - 1)
            let last = min(edges.count - 2, hit(CGPoint(x: 0, y: end)).row + 1)
            visible = Array(first...last)
        }
        if let editing, (0..<(edges.count - 1)).contains(editing), !visible.contains(editing) {
            visible.append(editing)
        }
        return visible
    }

    /// Visible content-space rectangle beneath the sticky column header rail.
    /// Keeps the cell-actions trigger aligned with un-occluded cells whether
    /// the table starts inside the viewport (`top >= 0`) or scrolls past it (`top < 0`).
    static func visibleContentRect(offsetX: CGFloat, top: CGFloat, viewportWidth: CGFloat,
                                   viewportHeight: CGFloat, zoom: CGFloat) -> CGRect {
        let scale = max(0.01, zoom)
        let visibleTop = max(0, -top / scale)
        let visibleBottom = (-top + viewportHeight) / scale - Self.rail
        return CGRect(x: offsetX, y: visibleTop,
                      width: max(0, viewportWidth),
                      height: max(0, visibleBottom - visibleTop))
    }

    /// Adaptive selection tint readable on light, dark and custom paper surfaces.
    static func selectionTint(darkPaper: Bool) -> Color {
        darkPaper
            ? Color(red: 0.25, green: 0.80, blue: 1.0)
            : Color(red: 0.02, green: 0.56, blue: 0.84)
    }

    static func ruleColor(darkPaper: Bool) -> Color {
        darkPaper ? Color.white.opacity(0.21) : Color.black.opacity(0.18)
    }

    /// Keep the ellipsis on an actual visible member, including sparse selections.
    func menuBox(_ range: VeritasTableCellRange, visible: CGRect) -> CGRect? {
        func clipped(_ scope: VeritasTableCellRange) -> CGRect? {
            let rect = box(scope).intersection(visible)
            return rect.width >= 26 && rect.height >= 28 ? rect : nil
        }
        if let members = range.customCells {
            var best: CGRect?
            for cell in members {
                let member = VeritasTableCellRange(tableID: range.tableID, anchorRow: cell.row, anchorCol: cell.col)
                guard let rect = clipped(member) else { continue }
                if let prior = best, rect.minY > prior.minY || (rect.minY == prior.minY && rect.maxX <= prior.maxX) { continue }
                best = rect
            }
            return best
        }
        return clipped(range)
    }

    func formulaBox(_ pick: DocsFormulaBuffer.Pick?, in table: VeritasTableObject) -> CGRect? {
        guard let pick, pick.members.count == 1, let start = pick.members.first,
              let end = pick.end, start != end else { return nil }
        let range = VeritasTableCellRange(tableID: table.id, anchorRow: start.row, anchorCol: start.col,
                                          extentRow: end.row, extentCol: end.col)
        guard range.fits(table), range.rowRange.upperBound + 1 < edges.count else { return nil }
        return box(range)
    }

    func box(_ range: VeritasTableCellRange) -> CGRect {
        let rows = range.rowRange
        return CGRect(x: columns.edge(range.colRange.lowerBound), y: edges[rows.lowerBound],
                      width: columns.span(range.colRange), height: edges[rows.upperBound + 1] - edges[rows.lowerBound])
    }
}

struct DocsGridStep {
    let destination: VeritasTableCellSelection
    let column: Bool

    static func edge(_ action: VeritasTableNavAction, table: VeritasTableObject, row: Int, col: Int) -> Self? {
        guard !table.isLocked, (0..<table.rows).contains(row), (0..<table.columns).contains(col) else { return nil }
        if action == .tab && col + 1 == table.columns {
            return Self(destination: .init(tableID: table.id, row: row, col: col + 1), column: true)
        }
        if action == .enter && row + 1 == table.rows {
            return Self(destination: .init(tableID: table.id, row: row + 1, col: col), column: false)
        }
        return nil
    }

    func apply(to table: inout VeritasTableObject) {
        guard !table.isLocked, table.id == destination.tableID else { return }
        if column && destination.col == table.columns {
            table.addColumn(preserveWidthPerCol: false)
        } else if !column && destination.row == table.rows {
            table.addRow()
        }
    }
}

enum DocsPickMode: Equatable {
    case normal, range, cells

    /// A plain tap enters text directly. Pages and formulas have separate
    /// destinations, so the first tap must leave their cell tools accessible.
    func beginsEditing(_ cell: VeritasTableCell, previous: VeritasTableCellRange?,
                       tableID: UUID, shift: Bool, toggle: Bool) -> Bool {
        guard self == .normal, !shift, !toggle else { return false }
        if cell.docsPageID == nil && cell.isFormula != true { return true }
        guard let previous, previous.tableID == tableID, previous.cellCount == 1 else { return false }
        return previous.contains(row: cell.row, col: cell.col)
    }

    func pick(_ id: UUID, at point: VeritasTableCellCoord, previous: VeritasTableCellRange?,
              shift: Bool = false, toggle: Bool = false) -> VeritasTableCellRange? {
        let old = previous.flatMap { $0.tableID == id ? $0 : nil }
        if toggle || (self == .cells && !shift) {
            if let old { return old.togglingCell(row: point.row, col: point.col) }
            return .init(tableID: id, anchorRow: point.row, anchorCol: point.col, customCells: [point])
        }
        if let old, shift || (self == .range && old.cellCount == 1) {
            let fixed = old.customCells?.sorted().first
            return .init(tableID: id, anchorRow: fixed?.row ?? old.anchorRow, anchorCol: fixed?.col ?? old.anchorCol,
                         extentRow: point.row, extentCol: point.col)
        }
        return .init(tableID: id, anchorRow: point.row, anchorCol: point.col)
    }
}

/// The marker sits at the grid origin inside the horizontal scroller. Convert
/// through UIKit so zoom, keyboard insets and Split panes share one transform.
@MainActor
private final class DocsGridScroll: NSObject {
    weak var marker: UIView?
    private var display: CADisplayLink?
    private var pointer: CGPoint?
    private var update: ((CGPoint) -> Void)?

    private func ancestors(_ view: UIView) -> [UIScrollView] {
        var node = view.superview
        var result = [UIScrollView]()
        while let current = node, result.count < 2 {
            if let scroll = current as? UIScrollView { result.append(scroll) }
            node = current.superview
        }
        return result
    }

    func reveal(_ rect: CGRect, animated: Bool, keyboard: CGRect?) {
        guard let marker, marker.window != nil else { return }
        let views = ancestors(marker)
        guard let x = views.first else { return }
        var local = marker.convert(rect, to: x)
        local.size.width = min(x.bounds.width, local.width)
        local.origin.y = x.bounds.minY
        local.size.height = 1
        x.scrollRectToVisible(local, animated: animated)
        guard views.count == 2 else { return }
        let y = views[1]
        var line = marker.convert(rect, to: y)
        line.size.height = min(line.height, max(32, y.bounds.height - 64))
        line.origin.x = y.bounds.minX
        line.size.width = 1
        line.origin.y -= 36
        line.size.height += 42
        if let keyboard, let window = marker.window {
            let frame = window.convert(keyboard, to: y)
            if frame.intersects(marker.convert(rect, to: y)) {
                line.size.height += max(0, y.bounds.maxY - frame.minY)
            }
        }
        y.scrollRectToVisible(line, animated: animated)
    }

    func follow(_ point: CGPoint, update: @escaping (CGPoint) -> Void) {
        guard let marker else { return }
        pointer = marker.convert(point, to: nil)
        self.update = update
        guard display == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        display = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let marker, marker.window != nil, let pointer else { stop(); return }
        let views = ancestors(marker)
        for (i, scroll) in views.enumerated() {
            let local = scroll.convert(pointer, from: nil)
            let rect = scroll.bounds
            let d = i == 0 ? local.x - rect.minX : local.y - rect.minY
            let span = i == 0 ? rect.width : rect.height
            let speed = min(0, d - 32) + max(0, d - span + 32)
            let delta = min(32, max(-32, speed)) * 14 * CGFloat(link.targetTimestamp - link.timestamp)
            if delta == 0 { continue }
            if i == 0 {
                scroll.contentOffset.x = max(0, min(scroll.contentSize.width - span, rect.minX + delta))
            } else {
                scroll.contentOffset.y = max(-scroll.adjustedContentInset.top,
                    min(scroll.contentSize.height + scroll.adjustedContentInset.bottom - span, rect.minY + delta))
            }
        }
        update?(marker.convert(pointer, from: nil))
    }

    func stop() {
        display?.invalidate()
        display = nil
        update = nil
        pointer = nil
    }
}

/// Stored per editor pane. Only capture an offset on page entry.
@MainActor
final class DocsGridPositions {
    private var markers = NSMapTable<NSUUID, UIView>.strongToWeakObjects()
    private var offsets = [UUID: CGFloat]()
    private var pending = Set<UUID>()

    func register(_ marker: UIView, table: UUID) {
        markers.setObject(marker, forKey: table as NSUUID)
        if offsets[table] != nil { pending.insert(table) }
    }

    private func horizontal(_ marker: UIView?) -> UIScrollView? {
        var view = marker?.superview
        while let parent = view {
            if let scroll = parent as? UIScrollView { return scroll }
            view = parent.superview
        }
        return nil
    }

    func capture(_ table: UUID) {
        offsets[table] = horizontal(markers.object(forKey: table as NSUUID))?.contentOffset.x
    }

    func restore(_ table: UUID) {
        guard pending.contains(table), let offset = offsets[table], let scroll = horizontal(markers.object(forKey: table as NSUUID)),
              scroll.bounds.width > 0, scroll.contentSize.width > 0 else { return }
        pending.remove(table)
        offsets[table] = nil
        scroll.contentOffset.x = max(0, min(offset, scroll.contentSize.width - scroll.bounds.width))
    }
}

private struct DocsGridOrigin: UIViewRepresentable {
    let scroll: DocsGridScroll
    let table: UUID
    let positions: DocsGridPositions?

    final class Marker: UIView {
        var tableID: UUID?
        var onLayout: (() -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    func makeUIView(context: Context) -> UIView {
        let view = Marker()
        view.tableID = table
        positions?.register(view, table: table)
        view.onLayout = { [weak positions, table] in positions?.restore(table) }
        view.isUserInteractionEnabled = false
        scroll.marker = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        if let marker = view as? Marker {
            if marker.tableID != table {
                marker.tableID = table
                positions?.register(marker, table: table)
            }
            marker.onLayout = { [weak positions, table] in positions?.restore(table) }
        }
        scroll.marker = view
    }
}

struct DocsTableGrid: View {
    let table: VeritasTableObject
    let layout: DocsGridLayout
    let selected: Bool
    let selection: VeritasTableCellRange?
    let mode: DocsPickMode
    let editing: VeritasTableCellSelection?
    let search: VeritasTableCellCoord?
    let zoom: CGFloat
    let viewportHeight: CGFloat
    let pane: Namespace.ID
    let keyboard: CGRect?
    let inset: CGFloat
    let reading: Bool
    let makeCell: (Int, Int) -> AnyView
    let menu: () -> AnyView
    let grip: () -> AnyView
    let resize: () -> AnyView
    let pick: (VeritasTableCellRange) -> Void
    let beginResize: () -> Void
    let commitResize: (VeritasTableObject, VeritasTableObject) -> Void
    let dragging: (Bool) -> Void
    var formula: DocsFormulaSession? = nil
    var positions: DocsGridPositions? = nil
    var darkPaper: Bool = false
    var paper: Color = .white
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var scroll = DocsGridScroll()
    @Namespace private var contentSpace
    @Namespace private var viewportSpace
    @State private var draft: VeritasTableCellRange?
    @State private var showingMenu = false
    @GestureState private var active = false
    @State private var dragLease = DocsDragLease()

    private var rail: CGFloat { DocsGridLayout.rail }
    private var tint: Color { DocsGridLayout.selectionTint(darkPaper: darkPaper) }
    private var railBackground: Color {
        guard selected || formula != nil else { return .clear }
        return darkPaper ? Color.white.opacity(0.065) : Color.black.opacity(0.035)
    }
    private var railForeground: Color { darkPaper ? Color.white.opacity(0.68) : Color.black.opacity(0.56) }
    private var ruleColor: Color { DocsGridLayout.ruleColor(darkPaper: darkPaper) }
    private var motion: Animation? { reduce ? nil : .spring(response: 0.24, dampingFraction: 0.9) }
    private var enabled: Bool { !reading && !table.isLocked && formula == nil }
    private var current: VeritasTableCellRange? {
        guard formula == nil, let scope = draft ?? selection, scope.fits(table) else { return nil }
        return scope
    }

    @State private var paneOffset: CGPoint = .zero

    private func reveal(searching: Bool = false) {
        let destination = formula.map { VeritasTableCellCoord(row: $0.draft.address.row, col: $0.draft.address.col) }
        let point = searching ? search : (destination ?? editing.map { VeritasTableCellCoord(row: $0.row, col: $0.col) } ?? search)
        guard let point, (0..<table.rows).contains(point.row), (0..<table.columns).contains(point.col) else { return }
        let target = VeritasTableCellRange(tableID: table.id, anchorRow: point.row, anchorCol: point.col)
        scroll.reveal(layout.box(target), animated: !reduce,
                      keyboard: keyboard?.offsetBy(dx: paneOffset.x, dy: paneOffset.y))
    }

    private func axis(_ index: Int, row: Bool) -> some View {
        let name = row ? "\(index + 1)" : String(TableAddress(0, index).name.dropLast())
        let highlighted = current.map { range in
            if let custom = range.customCells { return custom.contains { (row ? $0.row : $0.col) == index } }
            return (row ? range.rowRange : range.colRange).contains(index)
        } ?? false
        return Button {
            pick(row ? .axis(table, row: index) : .axis(table, column: index))
        } label: {
            Text(name).font(.caption2.weight(highlighted ? .semibold : .regular).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(highlighted ? tint : railForeground)
                .frame(width: row ? rail : layout.columns.width(index),
                       height: row ? layout.rowHeight(index) : rail)
                .background(highlighted ? tint.opacity(darkPaper ? 0.22 : 0.14) : Color.clear)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
            .accessibilityLabel((row ? "Select row " : "Select column ") + name)
    }

    private func finishDrag() {
        scroll.stop()
        guard draft != nil else { return }
        draft = nil
        dragging(false)
        dragLease.end()
    }

    private func drag(from initial: VeritasTableCellCoord?) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(contentSpace))
            .updating($active) { _, flag, _ in flag = true }
            .onChanged { value in
                guard enabled else { return }
                if draft == nil {
                    let anchor = initial ?? layout.hit(value.startLocation)
                    draft = .init(tableID: table.id, anchorRow: anchor.row, anchorCol: anchor.col)
                    dragging(true)
                    dragLease.begin()
                }
                updateDrag(value.location)
                scroll.follow(value.location) { updateDrag($0) }
            }
            .onEnded { value in
                defer { finishDrag() }
                updateDrag(value.location)
                if let draft, enabled, draft.fits(table) { pick(draft) }
            }
    }

    private func updateDrag(_ point: CGPoint) {
        guard var range = draft else { return }
        let cell = layout.hit(point)
        guard range.extentCol != cell.col || range.extentRow != cell.row else { return }
        range.extentRow = cell.row
        range.extentCol = cell.col
        draft = range
    }

    private func row(_ r: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<table.columns, id: \.self) { c in
                makeCell(r, c)
                    .frame(width: layout.columns.width(c), height: layout.rowHeight(r))
                    .clipped()
                    .overlay {
                        if let scope = current, scope.isArbitrarySet, scope.contains(row: r, col: c) {
                            Rectangle().fill(tint.opacity(0.14)).overlay(Rectangle().strokeBorder(tint, lineWidth: 1.5))
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .overlay {
            if !table.hasCustomBorder {
                layout.rules(row: r, columnCount: table.columns)
                    .stroke(ruleColor, lineWidth: DocsGridLayout.ruleWidth)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var outline: some View {
        if let scope = current, !scope.isArbitrarySet {
            let box = layout.box(scope)
            RoundedRectangle(cornerRadius: 3)
                .fill(tint.opacity(scope.isMultiCell ? 0.14 : (editing == nil ? 0.06 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(tint, lineWidth: 1.6))
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)
                .animation(active ? nil : motion, value: box)
            if enabled && mode == .normal && editing == nil {
                let endLeft = scope.extentCol < scope.anchorCol
                let endTop = scope.extentRow < scope.anchorRow
                Circle().fill(tint).overlay(Circle().stroke(darkPaper ? Color(white: 0.12) : .white, lineWidth: 1.5))
                    .frame(width: 10, height: 10)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
                    .highPriorityGesture(drag(from: .init(row: scope.anchorRow, col: scope.anchorCol)))
                    .position(x: endLeft ? box.minX + 5 : box.maxX - 5,
                              y: endTop ? box.minY + 5 : box.maxY - 5)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func cellActions(visible: CGRect) -> some View {
        if let scope = current, enabled, draft == nil,
           let box = layout.menuBox(scope, visible: visible) ?? (showingMenu ? layout.box(scope) : nil) {
            let buttonWidth = min(36, max(26, box.width))
            let buttonHeight = min(44, max(28, box.height - 4))
            Button { showingMenu = true } label: {
                Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: buttonWidth, height: buttonHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Cell actions, \(scope.docsLabel)")
                .popover(isPresented: $showingMenu) { menu().presentationCompactAdaptation(.popover) }
                .position(x: box.maxX - buttonWidth / 2, y: box.minY + min(22, box.height / 2))
                .transition(.scale.combined(with: .opacity))
        }
    }

    private func grid(_ rows: [Int], top: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(rows, id: \.self) { r in
                    row(r).position(x: layout.width / 2, y: layout.edges[r] + layout.rowHeight(r) / 2)
                }
            }
            .frame(width: layout.width, height: layout.height)
            .contentShape(Rectangle())
            .highPriorityGesture(drag(from: nil), including: mode == .range && enabled ? .all : .subviews)
            .allowsHitTesting(formula == nil)
            .accessibilityHidden(formula != nil)
            if enabled && selection != nil {
                GeometryReader { proxy in
                    let x = -proxy.frame(in: .named(viewportSpace)).minX
                    let visible = DocsGridLayout.visibleContentRect(
                        offsetX: x, top: top, viewportWidth: layout.viewport,
                        viewportHeight: viewportHeight, zoom: zoom
                    )
                    cellActions(visible: visible)
                }
            }
            outline
            if let formula {
                DocsFormulaSurface(session: formula, layout: layout, rows: rows,
                                   scroll: scroll, space: contentSpace, dragging: dragging)
                    .id(formula.draft.id)
            }
        }
        .frame(width: layout.width, height: layout.height)
        .background(DocsGridOrigin(scroll: scroll, table: table.id, positions: positions))
        .coordinateSpace(name: contentSpace)
    }

    private func headers(_ offset: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<table.columns, id: \.self) { c in axis(c, row: false) }
        }
        .background {
            if offset > 0 { paper.overlay(railBackground) }
            else { railBackground }
        }
        .overlay(alignment: .topLeading) {
            if enabled && selected && table.columns > 1 {
                TableColumnHandles(table: table, width: layout.width, height: layout.height,
                                   tint: tint, begin: beginResize, commit: commitResize)
                    .offset(y: rail / 2)
            }
        }
        .offset(y: offset)
    }

    private var summaryFooter: some View {
        HStack(spacing: 0) {
            ForEach(0..<table.columns, id: \.self) { c in
                let result = table.docsColumnSummary(forColumn: c)
                HStack(spacing: 4) {
                    if let result {
                        Text(result.operation.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        Text(result.formatted)
                            .font(.caption.monospacedDigit().weight(.semibold))
                    } else {
                        Text("—")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: layout.columns.width(c), height: DocsGridLayout.footerHeight)
                .overlay(alignment: .trailing) { Divider().opacity(0.45) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(DocsGridLayout.summaryAccessibilityLabel(
                    columnIndex: c,
                    operation: result?.operation.label,
                    formatted: result?.formatted
                ))
            }
        }
        .background(railBackground)
        .overlay(alignment: .top) { Divider() }
    }

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(pane))
            let global = geo.frame(in: .global)
            let origin = CGPoint(x: global.minX - frame.minX, y: global.minY - frame.minY)
            let top = geo.frame(in: .named("TextDocScrollSpace")).minY
            let sticky = min(max(0, -top / max(zoom, 0.01)), max(0, layout.height - rail))
            let visible = layout.visibleRows(top: top, height: viewportHeight, zoom: zoom, editing: editing?.row)
            HStack(alignment: .top, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ForEach(visible, id: \.self) { r in
                        axis(r, row: true).position(x: rail / 2, y: rail + layout.edges[r] + layout.rowHeight(r) / 2)
                    }
                    if layout.showsSummaryFooter {
                        Text("Σ")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(railForeground)
                            .frame(width: rail, height: DocsGridLayout.footerHeight)
                            .background(railBackground)
                            .position(x: rail / 2, y: rail + layout.height + DocsGridLayout.footerHeight / 2)
                            .accessibilityLabel(DocsStrings.label("Summary row"))
                    }
                }
                .frame(width: rail, height: layout.totalHeight)
                .background(railBackground)
                .overlay(alignment: .top) {
                    grip().allowsHitTesting(formula == nil).accessibilityHidden(formula != nil).frame(width: rail, height: rail)
                        .background { if sticky > 0 { paper.overlay(railBackground) } }
                        .offset(y: sticky)
                }
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        grid(visible, top: top).padding(.top, rail)
                            .overlay(alignment: .topLeading) { headers(sticky) }
                            .coordinateSpace(name: table.id)
                        if layout.showsSummaryFooter {
                            summaryFooter
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(width: layout.viewport, height: layout.totalHeight)
                .coordinateSpace(name: viewportSpace)
            }
            .onChange(of: origin, initial: true) { _, point in paneOffset = point }
        }
        .frame(width: layout.totalWidth, height: layout.totalHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            if selected && selection == nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(tint, lineWidth: 1.8)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if enabled && selected && selection == nil { resize() }
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(motion, value: selected)
        .onChange(of: active) { _, now in if !now { finishDrag() } }
        .onChange(of: mode) { _, _ in finishDrag(); showingMenu = false }
        .onChange(of: reading) { _, _ in finishDrag(); showingMenu = false }
        .onChange(of: selection) { _, next in
            guard showingMenu, let next, next.fits(table) else {
                showingMenu = false
                return
            }
            let target = next.customCells?.min() ?? .init(row: next.anchorRow, col: next.anchorCol)
            let anchor = VeritasTableCellRange(tableID: table.id, anchorRow: target.row, anchorCol: target.col)
            scroll.reveal(layout.box(anchor), animated: !reduce,
                          keyboard: keyboard?.offsetBy(dx: paneOffset.x, dy: paneOffset.y))
        }
        .onChange(of: formula?.draft.id) { _, _ in finishDrag(); showingMenu = false; reveal() }
        .onChange(of: editing, initial: true) { _, _ in reveal() }
        .onChange(of: search) { _, _ in reveal(searching: true) }
        .onChange(of: inset) { _, _ in if editing != nil || formula != nil { reveal() } }
        // Changing suggestion rows must not scroll a distant reference back to the destination.
        .onChange(of: viewportHeight) { _, _ in if editing != nil { reveal() } }
        .onChange(of: keyboard) { _, _ in
            if draft != nil { finishDrag() }
            if editing != nil || formula != nil { reveal() }
        }
        .onChange(of: layout.viewport) { _, _ in finishDrag(); reveal() }
        .onChange(of: table) { _, _ in finishDrag(); if !enabled { showingMenu = false } }
        .onChange(of: layout.height) { _, _ in if editing != nil { reveal() } }
        .onChange(of: selected) { _, now in if !now { finishDrag(); showingMenu = false } }
        .onChange(of: zoom) { _, _ in finishDrag(); reveal() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in finishDrag() }
        .onDisappear { finishDrag() }
    }
}

/// Reference controls share the live grid's content coordinates, scroll marker
/// and visible row window. The cell views underneath remain mounted.
private struct DocsFormulaSurface: View {
    @Environment(\.locale) private var locale
    @ObservedObject var session: DocsFormulaSession
    let layout: DocsGridLayout
    let rows: [Int]
    let scroll: DocsGridScroll
    let space: Namespace.ID
    let dragging: (Bool) -> Void
    @State private var original: DocsFormulaBuffer?
    @State private var anchor: TableAddress?
    @State private var last: TableAddress?
    @GestureState private var active = false
    @State private var dragLease = DocsDragLease()
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func address(_ point: CGPoint) -> TableAddress {
        let cell = layout.hit(point)
        return TableAddress(cell.row, cell.col)
    }

    private func update(_ point: CGPoint) {
        guard let anchor, original != nil else { return }
        let cell = address(point)
        guard cell != last else { return }
        last = cell
        session.select(cell, from: anchor)
    }

    private func finish(cancel: Bool = true) {
        guard let original else { return }
        scroll.stop()
        if cancel { session.buffer = original }
        self.original = nil
        anchor = nil
        last = nil
        session.dragging = false
        dragging(false)
        dragLease.end()
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(space))
            .updating($active) { _, value, _ in value = true }
            .onChanged { value in
                guard session.buffer.mode == .range, !session.composing, !session.retired else { return }
                if original == nil {
                    original = session.buffer
                    anchor = address(value.startLocation)
                    session.dragging = true
                    dragging(true)
                    dragLease.begin()
                }
                update(value.location)
                scroll.follow(value.location) { update($0) }
            }
            .onEnded { value in update(value.location); finish(cancel: false) }
    }

    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish

    private func reference(_ cell: TableAddress, grouped: Bool, dependencies: Set<TableAddress>, preview: DocsFormulaPreview?) -> some View {
        let destination = cell == session.draft.address
        let selected = session.buffer.pick?.contains(cell) == true
        let dependency = dependencies.contains(cell)
        let tint: Color = destination ? .cyan : selected ? .purple : .green
        let label = destination ? "ƒx" : selected ? cell.name : dependency ? "↳" + cell.name : ""
        let role = destination ? "destination" : selected ? "selected reference" : dependency ? "dependency" : "reference"
        let displayValue = session.referenceValue(cell, current: preview)
        return Button { session.select(cell) } label: {
            ZStack(alignment: .topTrailing) {
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                if !label.isEmpty {
                    if destination || !selected || !grouped {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(tint, lineWidth: 1.6)
                    }
                    if distinguish {
                        Text(label).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.5)
                            .padding(2).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                            .padding(2)
                    }
                }
            }
            .frame(width: layout.columns.width(cell.col), height: layout.rowHeight(cell.row))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: DocsFormulaAnchor.self, value: .bounds) { anchor in
            destination ? [session.draft.id: anchor] : [:]
        }
        .accessibilityLabel(DocsGridLayout.formulaReferenceAccessibilityLabel(
            cell: cell,
            role: role,
            value: displayValue
        ))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduce || session.dragging ? nil : .easeOut(duration: 0.14), value: label)
    }

    var body: some View {
        let box = layout.formulaBox(session.buffer.pick, in: session.draft.table)
        let preview = session.currentPreview(locale: locale)
        let dependencies = preview?.calculation.references(at: session.draft.address) ?? []
        ZStack(alignment: .topLeading) {
            if let box {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.purple, lineWidth: 1.6)
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ForEach(rows, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<session.draft.table.columns, id: \.self) { c in
                        reference(TableAddress(r, c), grouped: box != nil, dependencies: dependencies, preview: preview)
                    }
                }
                .position(x: layout.width / 2, y: layout.edges[r] + layout.rowHeight(r) / 2)
            }
        }
        .frame(width: layout.width, height: layout.height)
        .contentShape(Rectangle())
        .highPriorityGesture(drag, including: session.buffer.mode == .range ? .all : .subviews)
        .onChange(of: active) { _, now in if !now { finish() } }
        .onChange(of: layout.width) { _, _ in finish() }
        .onChange(of: session.buffer.mode) { _, _ in finish() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in finish() }
        .onDisappear { finish() }
    }
}
