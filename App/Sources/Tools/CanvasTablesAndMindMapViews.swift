import SwiftUI
import UIKit
import DocumentModel

public struct VeritasTableCellSelection: Equatable, Hashable, Sendable {
    public var tableID: UUID
    public var row: Int
    public var col: Int
    public init(tableID: UUID, row: Int, col: Int) {
        self.tableID = tableID
        self.row = row
        self.col = col
    }
}

public struct VeritasTableCellCoord: Equatable, Hashable, Sendable, Comparable {
    public var row: Int
    public var col: Int
    public init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.row != rhs.row ? lhs.row < rhs.row : lhs.col < rhs.col
    }
}

public struct VeritasTableCellRange: Equatable, Hashable, Sendable {
    public var tableID: UUID
    public var anchorRow: Int
    public var anchorCol: Int
    public var extentRow: Int
    public var extentCol: Int
    /// Non-nil when selecting arbitrary unrelated individual cells (via Cmd/Ctrl+Click or Multi-Select Cells mode).
    public var customCells: Set<VeritasTableCellCoord>?

    public init(
        tableID: UUID,
        anchorRow: Int,
        anchorCol: Int,
        extentRow: Int? = nil,
        extentCol: Int? = nil,
        customCells: Set<VeritasTableCellCoord>? = nil
    ) {
        self.tableID = tableID
        self.anchorRow = anchorRow
        self.anchorCol = anchorCol
        self.extentRow = extentRow ?? anchorRow
        self.extentCol = extentCol ?? anchorCol
        self.customCells = customCells
    }

    public var isArbitrarySet: Bool {
        customCells != nil
    }

    public var rowRange: ClosedRange<Int> {
        if let customCells, !customCells.isEmpty {
            let rows = customCells.map(\.row)
            return (rows.min() ?? anchorRow)...(rows.max() ?? anchorRow)
        }
        return min(anchorRow, extentRow)...max(anchorRow, extentRow)
    }

    public var colRange: ClosedRange<Int> {
        if let customCells, !customCells.isEmpty {
            let cols = customCells.map(\.col)
            return (cols.min() ?? anchorCol)...(cols.max() ?? anchorCol)
        }
        return min(anchorCol, extentCol)...max(anchorCol, extentCol)
    }

    public var resolvedCells: Set<VeritasTableCellCoord> {
        if let customCells { return customCells }
        var set = Set<VeritasTableCellCoord>()
        for r in rowRange {
            for c in colRange {
                set.insert(VeritasTableCellCoord(row: r, col: c))
            }
        }
        return set
    }

    public var selectedRows: [Int] {
        Array(Set(resolvedCells.map(\.row))).sorted()
    }

    public var selectedColumns: [Int] {
        Array(Set(resolvedCells.map(\.col))).sorted()
    }

    public var cellCount: Int {
        if let customCells { return customCells.count }
        return (rowRange.upperBound - rowRange.lowerBound + 1) * (colRange.upperBound - colRange.lowerBound + 1)
    }

    public var isMultiCell: Bool {
        cellCount > 1
    }

    public func contains(row: Int, col: Int) -> Bool {
        if let customCells {
            return customCells.contains(VeritasTableCellCoord(row: row, col: col))
        }
        return rowRange.contains(row) && colRange.contains(col)
    }

    public func togglingCell(row: Int, col: Int) -> VeritasTableCellRange? {
        var nextSet = resolvedCells
        let coord = VeritasTableCellCoord(row: row, col: col)
        if nextSet.contains(coord) {
            nextSet.remove(coord)
        } else {
            nextSet.insert(coord)
        }
        guard !nextSet.isEmpty else { return nil }
        return VeritasTableCellRange(
            tableID: tableID,
            anchorRow: row,
            anchorCol: col,
            extentRow: row,
            extentCol: col,
            customCells: nextSet
        )
    }

    public func clamped(rows: Int, columns: Int) -> VeritasTableCellRange {
        let maxR = max(0, rows - 1)
        let maxC = max(0, columns - 1)
        let clampedCustom: Set<VeritasTableCellCoord>? = customCells.map { set in
            let valid = set.map {
                VeritasTableCellCoord(row: max(0, min(maxR, $0.row)), col: max(0, min(maxC, $0.col)))
            }
            return Set(valid)
        }
        return VeritasTableCellRange(
            tableID: tableID,
            anchorRow: max(0, min(maxR, anchorRow)),
            anchorCol: max(0, min(maxC, anchorCol)),
            extentRow: max(0, min(maxR, extentRow)),
            extentCol: max(0, min(maxC, extentCol)),
            customCells: clampedCustom
        )
    }

    public var displayBadge: String {
        if let customCells {
            if customCells.count == 1, let only = customCells.first {
                return "R\(only.row + 1)C\(only.col + 1)"
            }
            return "\(customCells.count) cells"
        }
        let r1 = rowRange.lowerBound + 1
        let c1 = colRange.lowerBound + 1
        let r2 = rowRange.upperBound + 1
        let c2 = colRange.upperBound + 1
        if !isMultiCell {
            return "R\(r1)C\(c1)"
        }
        return "R\(r1)C\(c1):R\(r2)C\(c2) (\(cellCount))"
    }
}

public enum VeritasTableRangeHelper {
    // Only an explicit in-app formula copy carries intent. Never trust a prefix or
    // an external pasteboard type to enable evaluation.
    @MainActor private static var localCopy: (change: Int, payload: TableCellCopy)?

    @MainActor
    public static func copyTSV(from table: VeritasTableObject, range rawRange: VeritasTableCellRange,
                               formulas: Bool = false) -> String {
        let calculation = TableCalculation(table)
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        var lines: [String] = []
        for r in range.rowRange {
            let rowVals = range.colRange.map { c -> String in
                guard range.contains(row: r, col: c) else { return "" }
                let text = formulas ? table.cell(row: r, col: c).text : calculation.display(at: TableAddress(r, c))
                return text
                    .replacingOccurrences(of: "\t", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            lines.append(rowVals.joined(separator: "\t"))
        }
        let tsv = lines.joined(separator: "\n")
        let board = UIPasteboard.general
        board.string = tsv
        localCopy = nil
        if formulas {
            let selected = table.cells.filter { range.contains(row: $0.row, col: $0.col) }
            let origin = TableAddress(range.rowRange.lowerBound,range.colRange.lowerBound)
            localCopy = (board.changeCount, TableCellCopy(selected, origin: origin))
        }
        return tsv
    }

    @MainActor static var hasFormulaCopy: Bool {
        localCopy?.change == UIPasteboard.general.changeCount
    }

    @MainActor
    public static func pasteClipboard(into table: inout VeritasTableObject, startingAt range: VeritasTableCellRange) {
        guard !table.isLocked else { return }
        let board = UIPasteboard.general
        if let copy = localCopy, board.changeCount == copy.change {
            let destination = TableAddress(range.rowRange.lowerBound,range.colRange.lowerBound)
            copy.payload.paste(into: &table, at: destination)
        } else if let text = board.string {
            localCopy = nil
            pasteTSV(text, into: &table, startingAt: range)
        }
    }

    @discardableResult
    public static func pasteTSV(_ rawTSV: String, into table: inout VeritasTableObject, startingAt rawRange: VeritasTableCellRange) -> Bool {
        guard !table.isLocked else { return false }
        let normalized = rawTSV
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rowsText = normalized.components(separatedBy: "\n")
        if rowsText.count > 1 && rowsText.last?.isEmpty == true {
            rowsText.removeLast()
        }
        guard !rowsText.isEmpty else { return false }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let startR = range.rowRange.lowerBound
        let startC = range.colRange.lowerBound
        var didModify = false
        for (dr, line) in rowsText.enumerated() {
            let r = startR + dr
            guard r < table.rows else { break }
            let cols = line.components(separatedBy: "\t")
            for (dc, val) in cols.enumerated() {
                let c = startC + dc
                guard c < table.columns else { break }
                var cell = table.cell(row: r, col: c)
                cell.isFormula = nil
                cell.docsPageID = nil
                cell.text = val
                table.updateCell(cell)
                didModify = true
            }
        }
        return didModify
    }

    public static func applyFill(_ color: ColorRGBA?, to table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) {
        applyColor(color, key: \.fillColor, to: &table, range: rawRange)
    }

    static func applyColor(_ color: ColorRGBA?, key: WritableKeyPath<VeritasTableCell, ColorRGBA?>,
                           to table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) {
        guard !table.isLocked else { return }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        // A continuous color picker can send many changes. Scan the grid once,
        // then materialize any selected coordinates missing from a sparse table.
        var remaining = range.resolvedCells
        for i in table.cells.indices {
            let coord = VeritasTableCellCoord(row: table.cells[i].row, col: table.cells[i].col)
            if remaining.remove(coord) != nil { table.cells[i][keyPath: key] = color }
            if remaining.isEmpty { break }
        }
        for coord in remaining.sorted() {
            var cell = VeritasTableCell(row: coord.row, col: coord.col)
            cell[keyPath: key] = color
            table.cells.append(cell)
        }
    }

    public static func toggleBold(in table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) {
        guard !table.isLocked else { return }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let coords = range.resolvedCells
        let allBold = !coords.isEmpty && coords.allSatisfy { table.cell(row: $0.row, col: $0.col).isBold }
        let targetBold = !allBold
        for coord in coords {
            var cell = table.cell(row: coord.row, col: coord.col)
            cell.isBold = targetBold
            table.updateCell(cell)
        }
    }

    public static func cycleAlignment(in table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) {
        guard !table.isLocked else { return }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let coords = range.resolvedCells.sorted()
        guard let first = coords.first else { return }
        let firstAlign = table.cell(row: first.row, col: first.col).alignmentRaw
        let nextAlign = (firstAlign + 1) % 3
        for coord in coords {
            var cell = table.cell(row: coord.row, col: coord.col)
            cell.alignmentRaw = nextAlign
            table.updateCell(cell)
        }
    }

    public static func clearCells(in table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) {
        guard !table.isLocked else { return }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        for coord in range.resolvedCells {
            var cell = table.cell(row: coord.row, col: coord.col)
            cell.isFormula = nil
            cell.docsPageID = nil
            cell.text = ""
            table.updateCell(cell)
        }
    }

    @discardableResult
    public static func deleteSelectedRows(in table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) -> Bool {
        guard !table.isLocked else { return false }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let rowsToDelete = range.selectedRows
        guard table.rows > 1, !rowsToDelete.isEmpty, rowsToDelete.count < table.rows else { return false }
        for r in rowsToDelete.reversed() {
            table.removeRow(at: r)
        }
        return true
    }

    @discardableResult
    public static func deleteSelectedColumns(in table: inout VeritasTableObject, range rawRange: VeritasTableCellRange) -> Bool {
        guard !table.isLocked else { return false }
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let colsToDelete = range.selectedColumns
        guard table.columns > 1, !colsToDelete.isEmpty, colsToDelete.count < table.columns else { return false }
        for c in colsToDelete.reversed() {
            table.removeColumn(at: c)
        }
        return true
    }
}

/// Transparent tap recognizer reporting hardware-keyboard `Shift` and `Command/Control`
/// modifier state for multi-cell range clicks and arbitrary unrelated individual cell selection.
public struct VeritasTableShiftTapOverlay: UIViewRepresentable {
    public let onModifierTap: (_ isShiftClick: Bool, _ isToggleCellClick: Bool) -> Void

    public init(onTap: @escaping (_ isShiftClick: Bool) -> Void) {
        self.onModifierTap = { isShift, _ in onTap(isShift) }
    }

    public init(onModifierTap: @escaping (_ isShiftClick: Bool, _ isToggleCellClick: Bool) -> Void) {
        self.onModifierTap = onModifierTap
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onModifierTap: onModifierTap) }

    public func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        v.addGestureRecognizer(tap)
        return v
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onModifierTap = onModifierTap
    }

    public final class Coordinator: NSObject {
        var onModifierTap: (Bool, Bool) -> Void
        init(onModifierTap: @escaping (Bool, Bool) -> Void) { self.onModifierTap = onModifierTap }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            let flags = gesture.modifierFlags
            onModifierTap(flags.contains(.shift), flags.contains(.command) || flags.contains(.control))
        }
    }
}

public struct VeritasMindMapNodeSelection: Equatable, Hashable, Sendable {
    public var mapID: UUID
    public var nodeID: UUID
    public init(mapID: UUID, nodeID: UUID) {
        self.mapID = mapID
        self.nodeID = nodeID
    }
}

/// Combined canvas layer for Tables, Mind Maps, and Pins so `NoteEditorView` stays compact.
public struct CanvasRichObjectsOverlayLayer: View {
    @Binding public var document: VeritasDocument
    public let viewport: CanvasViewportTransform
    public let palette: VeritasThemePalette
    public let isDarkPaper: Bool
    public let contentMatchesTheme: Bool
    @Binding public var selectedTableID: UUID?
    @Binding public var editingCell: VeritasTableCellSelection?
    @Binding public var selectedNodeRef: VeritasMindMapNodeSelection?
    @Binding public var editingPinID: UUID?
    public var containerSize: CGSize = CGSize(width: 1024, height: 768)
    public var lassoShiftedMindMapIDs: Set<UUID> = []
    public var lassoShiftedPinIDs: Set<UUID> = []
    public var lassoShiftedTableIDs: Set<UUID> = []
    public var lassoDragTranslation: Vec2 = .zero
    public let clampTableRect: (RectD) -> RectD
    public var coordinateSpaceName: String = "EditorCanvasSpace"
    public var onInteraction: (() -> Void)? = nil
    public var onDuplicatePin: ((UUID) -> Void)? = nil
    public let onPushUndo: () -> Void
    public let onSave: () -> Void

    public init(
        document: Binding<VeritasDocument>,
        viewport: CanvasViewportTransform,
        palette: VeritasThemePalette,
        isDarkPaper: Bool,
        contentMatchesTheme: Bool,
        selectedTableID: Binding<UUID?>,
        editingCell: Binding<VeritasTableCellSelection?>,
        selectedNodeRef: Binding<VeritasMindMapNodeSelection?>,
        editingPinID: Binding<UUID?>,
        containerSize: CGSize = CGSize(width: 1024, height: 768),
        lassoShiftedMindMapIDs: Set<UUID> = [],
        lassoShiftedPinIDs: Set<UUID> = [],
        lassoShiftedTableIDs: Set<UUID> = [],
        lassoDragTranslation: Vec2 = .zero,
        clampTableRect: @escaping (RectD) -> RectD = { $0 },
        coordinateSpaceName: String = "EditorCanvasSpace",
        onInteraction: (() -> Void)? = nil,
        onDuplicatePin: ((UUID) -> Void)? = nil,
        onPushUndo: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        self._document = document
        self.viewport = viewport
        self.palette = palette
        self.isDarkPaper = isDarkPaper
        self.contentMatchesTheme = contentMatchesTheme
        self._selectedTableID = selectedTableID
        self._editingCell = editingCell
        self._selectedNodeRef = selectedNodeRef
        self._editingPinID = editingPinID
        self.containerSize = containerSize
        self.lassoShiftedMindMapIDs = lassoShiftedMindMapIDs
        self.lassoShiftedPinIDs = lassoShiftedPinIDs
        self.lassoShiftedTableIDs = lassoShiftedTableIDs
        self.lassoDragTranslation = lassoDragTranslation
        self.clampTableRect = clampTableRect
        self.coordinateSpaceName = coordinateSpaceName
        self.onInteraction = onInteraction
        self.onDuplicatePin = onDuplicatePin
        self.onPushUndo = onPushUndo
        self.onSave = onSave
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            if !document.tables.isEmpty {
                VeritasTableOverlayLayer(
                    document: $document,
                    viewport: viewport,
                    palette: palette,
                    isDarkPaper: isDarkPaper,
                    contentMatchesTheme: contentMatchesTheme,
                    selectedTableID: $selectedTableID,
                    editingCell: $editingCell,
                    lassoShiftedTableIDs: lassoShiftedTableIDs,
                    lassoDragTranslation: lassoDragTranslation,
                    clampTableRect: clampTableRect,
                    coordinateSpaceName: coordinateSpaceName,
                    containerSize: containerSize,
                    onInteraction: onInteraction,
                    onPushUndo: onPushUndo,
                    onSave: onSave
                )
            }
            if !document.mindMaps.isEmpty {
                VeritasMindMapOverlayLayer(
                    document: $document,
                    viewport: viewport,
                    palette: palette,
                    isDarkPaper: isDarkPaper,
                    selectedNodeRef: $selectedNodeRef,
                    containerSize: containerSize,
                    lassoShiftedMindMapIDs: lassoShiftedMindMapIDs,
                    lassoDragTranslation: lassoDragTranslation,
                    coordinateSpaceName: coordinateSpaceName,
                    onInteraction: onInteraction,
                    onPushUndo: onPushUndo,
                    onSave: onSave
                )
            }
            if !document.pins.isEmpty {
                CanvasPinsOverlayLayer(
                    document: $document,
                    viewport: viewport,
                    palette: palette,
                    editingPinID: $editingPinID,
                    containerSize: containerSize,
                    lassoShiftedPinIDs: lassoShiftedPinIDs,
                    lassoDragTranslation: lassoDragTranslation,
                    coordinateSpaceName: coordinateSpaceName,
                    onInteraction: onInteraction,
                    onDuplicate: onDuplicatePin,
                    onPushUndo: onPushUndo,
                    onSave: onSave
                )
            }
        }
    }
}

/// Interactive Tables and Mind Maps layer for both Paged/Whiteboard canvas notes.
public struct VeritasTableOverlayLayer: View {
    @Binding public var document: VeritasDocument
    public let viewport: CanvasViewportTransform
    public let palette: VeritasThemePalette
    public let isDarkPaper: Bool
    public let contentMatchesTheme: Bool
    @Binding public var selectedTableID: UUID?
    @Binding public var editingCell: VeritasTableCellSelection?
    public var lassoShiftedTableIDs: Set<UUID> = []
    public var lassoDragTranslation: Vec2 = .zero
    public let clampTableRect: (RectD) -> RectD
    public var coordinateSpaceName: String = "EditorCanvasSpace"
    public var containerSize: CGSize = CGSize(width: 1024, height: 768)
    public var onInteraction: (() -> Void)? = nil
    public let onPushUndo: () -> Void
    public let onSave: () -> Void

    @State private var formulaDraft: TableFormulaDraft?
    @State private var formulaResults: [UUID: TableCalculation] = [:]
    @State private var liveTableTransform: TableTransformDraft?
    @State private var showCellFillPopover = false
    @State private var showMultiCellFillPopover = false
    @State private var showFormatMenu = false
    @State private var selectedCellRange: VeritasTableCellRange?
    @State private var isMultiSelectCellMode = false
    @State private var rangeDragAnchorCell: (row: Int, col: Int)?
    @GestureState private var isCellRangeDragActive = false
    @GestureState private var isTableTransformActive = false

    public init(
        document: Binding<VeritasDocument>,
        viewport: CanvasViewportTransform,
        palette: VeritasThemePalette,
        isDarkPaper: Bool,
        contentMatchesTheme: Bool,
        selectedTableID: Binding<UUID?>,
        editingCell: Binding<VeritasTableCellSelection?>,
        lassoShiftedTableIDs: Set<UUID> = [],
        lassoDragTranslation: Vec2 = .zero,
        clampTableRect: @escaping (RectD) -> RectD = { $0 },
        coordinateSpaceName: String = "EditorCanvasSpace",
        containerSize: CGSize = CGSize(width: 1024, height: 768),
        onInteraction: (() -> Void)? = nil,
        onPushUndo: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        self._document = document
        self.viewport = viewport
        self.palette = palette
        self.isDarkPaper = isDarkPaper
        self.contentMatchesTheme = contentMatchesTheme
        self._selectedTableID = selectedTableID
        self._editingCell = editingCell
        self.lassoShiftedTableIDs = lassoShiftedTableIDs
        self.lassoDragTranslation = lassoDragTranslation
        self.clampTableRect = clampTableRect
        self.coordinateSpaceName = coordinateSpaceName
        self.containerSize = containerSize
        self.onInteraction = onInteraction
        self.onPushUndo = onPushUndo
        self.onSave = onSave
    }

    public var body: some View {
        let visRect = viewport.visibleCanvasRect(viewSize: containerSize).insetBy(dx: -240, dy: -240)
        let visibleTables = document.tables.filter { table in
            if selectedTableID == table.id ||
                editingCell?.tableID == table.id ||
                liveTableTransform?.id == table.id ||
                lassoShiftedTableIDs.contains(table.id) {
                return true
            }
            return visRect.intersects(table.rect.rotatedBounds(by: table.rotation))
        }
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(visibleTables, id: \.id) { table in
                tableCard(for: table)
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        .modifier(TableFormulaHost(document: $document, editing: $editingCell,
                                   draft: $formulaDraft, calculations: $formulaResults,
                                   accent: palette.accentBlue) { id, updated in
            editingCell = nil
            mutateTable(tableID: id, clampGeometry: false) { $0.updateCell(updated) }
        })
        .onChange(of: selectedTableID) { _, newID in
            if newID == nil || selectedCellRange?.tableID != newID {
                selectedCellRange = nil
                isMultiSelectCellMode = false
            }
        }
        .onChange(of: editingCell) { _, newCell in
            if let cell = newCell {
                selectedCellRange = VeritasTableCellRange(tableID: cell.tableID, anchorRow: cell.row, anchorCol: cell.col)
            }
        }
        .onChange(of: isCellRangeDragActive) { _, active in
            if !active {
                rangeDragAnchorCell = nil
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            }
        }
        .onChange(of: isTableTransformActive) { _, active in
            if !active { finishTableTransform() }
        }
        .onDisappear {
            if rangeDragAnchorCell != nil {
                rangeDragAnchorCell = nil
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            }
            finishTableTransform()
        }
    }

    private func finishTableTransform(commit id: UUID? = nil) {
        guard let draft = liveTableTransform else { return }
        defer {
            liveTableTransform = nil
            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        }
        guard id == draft.id, draft.canCommit(in: document) else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            mutateTable(tableID: draft.id, clampGeometry: false) { $0.rect = draft.rect }
        }
    }

    @ViewBuilder
    private func tableCard(for table: VeritasTableObject) -> some View {
        // Lasso move/resize shifts the rendered card live; the document rect is
        // only rewritten when the gesture commits, mirroring mind maps & pins.
        let liveOv = (liveTableTransform?.id == table.id) ? liveTableTransform : nil
        let isPureLiveMove = liveOv != nil
            && abs((liveOv?.rect.width ?? 0) - table.rect.width) < 1e-4
            && abs((liveOv?.rect.height ?? 0) - table.rect.height) < 1e-4
            && abs((liveOv?.rotation ?? 0) - table.rotation) < 1e-4
        let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? table.rect
        let activeRot = liveOv?.rotation ?? table.rotation
        let gpuDelta: Vec2 = {
            if isPureLiveMove, let ov = liveOv {
                return Vec2(ov.rect.x - table.rect.x, ov.rect.y - table.rect.y)
            }
            if liveOv == nil && lassoShiftedTableIDs.contains(table.id) {
                return lassoDragTranslation
            }
            return .zero
        }()
        let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
        let offsetPt = CGSize(
            width: CGFloat(gpuDelta.x) * viewport.zoom,
            height: CGFloat(gpuDelta.y) * viewport.zoom
        )
        let w = CGFloat(baseRect.width) * viewport.zoom
        let h = CGFloat(baseRect.height) * viewport.zoom
        let isSel = (selectedTableID == table.id)
        let isEditingThisTable = (editingCell?.tableID == table.id)
        let layout = table.columnLayout(width: w)
        let rowHeight = h / CGFloat(max(1, table.rows))
        let activeBorder = isSel ? palette.accentBlue : Color(rgba: isDarkPaper && contentMatchesTheme ? table.borderColor.invertedForDarkPaper() : table.borderColor)

        ZStack(alignment: .topLeading) {
            // Grid body
            VStack(spacing: 0) {
                ForEach(0..<max(1, table.rows), id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<max(1, table.columns), id: \.self) { c in
                            tableCellView(table: table, row: r, col: c, isSel: isSel)
                                .frame(width: layout.width(c), height: rowHeight)
                                .clipped()
                        }
                    }
                }
            }
            .frame(width: w, height: h)
            .overlay(
                Rectangle()
                    .stroke(activeBorder, lineWidth: isSel ? 2.0 : CGFloat(table.borderWidth) * viewport.zoom)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                onInteraction?()
                selectedTableID = table.id
            }
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(coordinateSpaceName))
                    .updating($isTableTransformActive) { _, state, _ in state = true }
                    .onChanged { val in
                        guard isSel, !table.isLocked, editingCell == nil else { return }
                        if liveTableTransform == nil { onInteraction?() }
                        var draft = liveTableTransform ?? TableTransformDraft(documentID: document.id, table: table)
                        guard draft.id == table.id else { return }
                        let base = draft.original.rect
                        draft.rect = clampTableRect(RectD(
                            x: base.x + Double(val.translation.width / viewport.zoom),
                            y: base.y + Double(val.translation.height / viewport.zoom),
                            width: base.width, height: base.height))
                        liveTableTransform = draft
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                    }
                    .onEnded { _ in finishTableTransform(commit: table.id) }
            )

            // Selected Handles & Floating Action Bars
            if isSel && !table.isLocked {
                let activeRange: VeritasTableCellRange? = {
                    if let r = selectedCellRange, r.tableID == table.id {
                        return r.clamped(rows: table.rows, columns: table.columns)
                    }
                    if let ec = editingCell, ec.tableID == table.id {
                        return VeritasTableCellRange(tableID: table.id, anchorRow: ec.row, anchorCol: ec.col)
                            .clamped(rows: table.rows, columns: table.columns)
                    }
                    return nil
                }()

                if table.columns > 1 {
                    TableColumnHandles(table: table, width: w, height: h, tint: palette.accentBlue,
                                       begin: { onInteraction?() }) { original, updated in
                        guard document.tables.first(where: { $0.id == original.id }) == original else { return }
                        mutateTable(tableID: original.id, clampGeometry: false) { $0.applyGrid(from: updated) }
                    }
                }

                if let activeRange {
                    let cellH = rowHeight

                    if activeRange.isArbitrarySet {
                        ForEach(Array(activeRange.resolvedCells), id: \.self) { coord in
                            let cx = layout.center(coord.col)
                            let cy = (CGFloat(coord.row) + 0.5) * cellH
                            Rectangle()
                                .fill(palette.accentBlue.opacity(0.18))
                                .overlay(Rectangle().stroke(palette.accentBlue, lineWidth: 1.8))
                                .frame(width: layout.width(coord.col), height: cellH)
                                .position(x: cx, y: cy)
                                .allowsHitTesting(false)
                        }
                    } else {
                        let rx = layout.edge(activeRange.colRange.lowerBound)
                        let ry = CGFloat(activeRange.rowRange.lowerBound) * cellH
                        let rw = layout.span(activeRange.colRange)
                        let rh = CGFloat(activeRange.rowRange.count) * cellH
                        let isAtBottomRightCorner = (activeRange.rowRange.upperBound == table.rows - 1 && activeRange.colRange.upperBound == table.columns - 1)
                        let dotX = rx + rw - (isAtBottomRightCorner ? 9 : 0)
                        let dotY = ry + rh - (isAtBottomRightCorner ? 9 : 0)

                        if activeRange.isMultiCell {
                            Rectangle()
                                .fill(palette.accentBlue.opacity(0.18))
                                .frame(width: rw, height: rh)
                                .position(x: rx + rw * 0.5, y: ry + rh * 0.5)
                                .allowsHitTesting(false)
                        }
                        Rectangle()
                            .stroke(palette.accentBlue, lineWidth: activeRange.isMultiCell ? 2.0 : 1.5)
                            .frame(width: rw, height: rh)
                            .position(x: rx + rw * 0.5, y: ry + rh * 0.5)
                            .allowsHitTesting(false)

                        // Corner selection drag dot (Apple Numbers / Sheets style)
                        ZStack {
                            Color.clear.frame(width: 36, height: 36).contentShape(Rectangle())
                            Circle()
                                .fill(palette.accentBlue)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .frame(width: 11, height: 11)
                                .shadow(radius: 2)
                        }
                        .position(x: dotX, y: dotY)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(table.id))
                                .updating($isCellRangeDragActive) { _, state, _ in
                                    state = true
                                }
                                .onChanged { val in
                                    onInteraction?()
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                                    if rangeDragAnchorCell == nil {
                                        rangeDragAnchorCell = (activeRange.anchorRow, activeRange.anchorCol)
                                    }
                                    guard let anchor = rangeDragAnchorCell else { return }
                                    let targetCol = layout.column(at: val.location.x)
                                    let targetRow = max(0, min(table.rows - 1, Int(floor(val.location.y / max(1, cellH)))))
                                    let nextRange = VeritasTableCellRange(
                                        tableID: table.id,
                                        anchorRow: anchor.row,
                                        anchorCol: anchor.col,
                                        extentRow: targetRow,
                                        extentCol: targetCol
                                    )
                                    selectedCellRange = nextRange
                                    if nextRange.isMultiCell {
                                        editingCell = nil
                                    }
                                }
                                .onEnded { _ in
                                    rangeDragAnchorCell = nil
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                                }
                        )
                    }
                }

                // Right "+" button to add Column
                Button {
                    guard let idx = document.tables.firstIndex(where: { $0.id == table.id && !$0.isLocked }) else { return }
                    onPushUndo()
                    document.tables[idx].addColumn()
                    document.tables[idx].rect = clampTableRect(document.tables[idx].rect)
                    document.modifiedAt = Date()
                    onSave()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.accentBlue, Color.white)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                        .shadow(color: .black.opacity(0.22), radius: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add column")
                .position(x: w + 18, y: h * 0.5)

                // Bottom "+" button to add Row
                Button {
                    guard let idx = document.tables.firstIndex(where: { $0.id == table.id && !$0.isLocked }) else { return }
                    onPushUndo()
                    document.tables[idx].addRow()
                    document.tables[idx].rect = clampTableRect(document.tables[idx].rect)
                    document.modifiedAt = Date()
                    onSave()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.accentBlue, Color.white)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                        .shadow(color: .black.opacity(0.22), radius: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add row")
                .position(x: w * 0.5, y: h + 18)

                // Bottom-right corner resize knob
                ZStack {
                    Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.2))
                        .frame(width: 14, height: 14)
                        .shadow(radius: 2)
                }
                .position(x: w, y: h)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                        .updating($isTableTransformActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            guard !table.isLocked else { return }
                            if liveTableTransform == nil { onInteraction?() }
                            var draft = liveTableTransform ?? TableTransformDraft(documentID: document.id, table: table)
                            guard draft.id == table.id else { return }
                            let currentTable = draft.original
                            let base = currentTable.rect
                            let worldDx = Double(val.translation.width / viewport.zoom)
                            let worldDy = Double(val.translation.height / viewport.zoom)
                            let rot = currentTable.rotation
                            let dx = abs(rot) > 1e-4 ? (worldDx * cos(-rot) - worldDy * sin(-rot)) : worldDx
                            let dy = abs(rot) > 1e-4 ? (worldDx * sin(-rot) + worldDy * cos(-rot)) : worldDy
                            let nw = max(Double(currentTable.columns) * 56.0, base.width + dx)
                            let nh = max(Double(currentTable.rows) * 30.0, base.height + dy)
                            var cand = RectD(x: base.x, y: base.y, width: nw, height: nh)
                            if abs(rot) > 1e-4 {
                                let ldx = cand.midX - base.midX
                                let ldy = cand.midY - base.midY
                                let worldCx = base.midX + ldx * cos(rot) - ldy * sin(rot)
                                let worldCy = base.midY + ldx * sin(rot) + ldy * cos(rot)
                                cand = RectD(x: worldCx - nw * 0.5, y: worldCy - nh * 0.5, width: nw, height: nh)
                            }
                            draft.rect = clampTableRect(cand)
                            liveTableTransform = draft
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        }
                        .onEnded { _ in finishTableTransform(commit: table.id) }
                )

                // Contextual Pill (Multi-cell range vs single-cell vs Table-level)
                if let range = selectedCellRange, range.tableID == table.id, (range.isMultiCell || isMultiSelectCellMode) {
                    multiCellActionPill(table: table, range: range)
                        .position(x: w * 0.5, y: h + 58)
                } else if isEditingThisTable, let ec = editingCell {
                    cellFormattingPill(tableID: table.id, row: ec.row, col: ec.col)
                        .position(x: w * 0.5, y: h + 58)
                } else {
                    tableActionPill(table: table)
                        .position(x: w * 0.5, y: -(VeritasFloatingPillMetrics.minHeight * 0.5 + 8))
                }
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .coordinateSpace(name: table.id)
        .rotationEffect(.radians(activeRot))
        .transformEffect(CGAffineTransform(translationX: tl.x + offsetPt.width, y: tl.y + offsetPt.height))
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
        .zIndex(isSel ? 100_005 : table.zOrder)
    }

    @ViewBuilder
    private func tableCellView(table: VeritasTableObject, row: Int, col: Int, isSel: Bool) -> some View {
        let documentID = document.id
        let cell = table.cell(row: row, col: col)
        let isHeader = table.isHeader(row: row, col: col)
        let displayed = cell.isFormula == true || cell.numberFormat != nil
            ? (formulaResults[table.id]?.display(cell) ?? (cell.isFormula == true ? "…" : cell.text)) : cell.text
        let isEditingThisCell = (editingCell?.tableID == table.id && editingCell?.row == row && editingCell?.col == col)
        let borderColor = isSel ? palette.accentBlue.opacity(0.6) : Color(rgba: isDarkPaper && contentMatchesTheme ? table.borderColor.invertedForDarkPaper() : table.borderColor)
        let defaultTextColor: Color = isDarkPaper ? .white : .black
        let textCol: Color = cell.textColor.map { Color(rgba: (isDarkPaper && contentMatchesTheme) ? $0.invertedForDarkPaper() : $0) } ?? defaultTextColor
        let align: Alignment = cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .trailing : .leading)
        let textAlign: TextAlignment = cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .trailing : .leading)
        let nsAlign: NSTextAlignment = cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .right : .left)

        ZStack(alignment: align) {
            if let fill = table.fillColor(for: cell) {
                Color(rgba: isDarkPaper && contentMatchesTheme ? fill.invertedForDarkPaper() : fill)
            } else if isHeader {
                palette.accentBlue.opacity(0.14)
            } else {
                Color.clear
            }

            if isEditingThisCell && cell.isFormula != true && !table.isLocked {
                TableCellTextEditorView(
                    text: Binding(
                        get: {
                            // A departing editor must not overwrite the new occupant after a row move.
                            guard let live = document.tables.first(where: { $0.id == table.id })?.cells.first(where: {
                                $0.row == row && $0.col == col
                            }), live.id == cell.id, live.isFormula != true else { return cell.text }
                            return live.text
                        },
                        set: { newVal in
                            if let idx = document.tables.firstIndex(where: { $0.id == table.id }) {
                                var updated = document.tables[idx].cells.first {
                                    $0.row == row && $0.col == col
                                } ?? cell
                                guard editingCell == VeritasTableCellSelection(tableID: table.id, row: row, col: col),
                                      updated.id == cell.id, updated.isFormula != true, !document.tables[idx].isLocked else { return }
                                updated.text = newVal
                                document.tables[idx].updateCell(updated)
                                document.modifiedAt = Date()
                                onSave()
                            }
                        }
                    ),
                    fontSize: max(0.5, CGFloat(cell.fontSize) * viewport.zoom),
                    isBold: cell.isBold || isHeader,
                    isItalic: cell.isItalic,
                    isUnderline: cell.isUnderline,
                    isStrikethrough: cell.isStrikethrough,
                    textColor: UIColor(textCol),
                    textAlignment: nsAlign,
                    horizontalInset: 6 * viewport.zoom,
                    verticalInset: 4 * viewport.zoom,
                    cellLabel: table.accessibleCellLabel(cell, calculation: formulaResults[table.id]),
                    isCurrent: {
                        guard document.id == documentID,
                              editingCell == VeritasTableCellSelection(tableID: table.id, row: row, col: col),
                              let live = document.tables.first(where: { $0.id == table.id }) else { return false }
                        return live.canEditCell(cell)
                    },
                    onPasteFormula: {
                        pasteCells(table, range: VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col))
                    },
                    onStartFormula: {
                        formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
                    },
                    onBeginFirstEdit: {
                        onPushUndo()
                    },
                    onCommit: {
                        onSave()
                    },
                    onNavigate: { action in
                        guard let liveTable = document.tables.first(where: { $0.id == table.id }), liveTable.canEditCell(cell) else { return }
                        VeritasTableNavigationHelper.navigate(
                            action: action,
                            tableID: table.id,
                            row: row,
                            col: col,
                            rows: liveTable.rows,
                            columns: liveTable.columns,
                            appendRow: {
                                mutateTable(tableID: table.id) { $0.addRow() }
                            },
                            updateSelection: { nextCell in
                                editingCell = nextCell
                            }
                        )
                    }
                )
                .id("\(table.id.uuidString)-\(row)-\(col)")
            } else {
                Text(displayed)
                    .font(.system(
                        size: max(0.5, CGFloat(cell.fontSize) * viewport.zoom),
                        weight: cell.isBold || isHeader ? .bold : .regular
                    ))
                    .italic(cell.isItalic)
                    .underline(cell.isUnderline)
                    .strikethrough(cell.isStrikethrough)
                    .foregroundStyle(textCol)
                    .multilineTextAlignment(textAlign)
                    .padding(.horizontal, 6 * viewport.zoom)
                    .padding(.vertical, 4 * viewport.zoom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            Rectangle()
                .stroke(borderColor, lineWidth: isEditingThisCell ? 2.0 : CGFloat(table.borderWidth) * 0.7 * viewport.zoom)
                .allowsHitTesting(false)
        )
        .overlay {
            if !isEditingThisCell || cell.isFormula == true {
                VeritasTableShiftTapOverlay { isShiftClick, isToggleCellClick in
                    guard !table.isLocked else { return }
                    onInteraction?()
                    selectedTableID = table.id
                    if isToggleCellClick || (isMultiSelectCellMode && selectedTableID == table.id) {
                        editingCell = nil
                        if let existing = selectedCellRange, existing.tableID == table.id {
                            if let toggled = existing.togglingCell(row: row, col: col) {
                                selectedCellRange = toggled.clamped(rows: table.rows, columns: table.columns)
                            } else {
                                selectedCellRange = nil
                            }
                        } else {
                            selectedCellRange = VeritasTableCellRange(
                                tableID: table.id,
                                anchorRow: row,
                                anchorCol: col,
                                customCells: [VeritasTableCellCoord(row: row, col: col)]
                            )
                        }
                    } else if isShiftClick,
                              let existing = (selectedCellRange?.tableID == table.id ? selectedCellRange : nil)
                                ?? (editingCell?.tableID == table.id ? editingCell.map { VeritasTableCellRange(tableID: table.id, anchorRow: $0.row, anchorCol: $0.col) } : nil) {
                        let nextRange = VeritasTableCellRange(
                            tableID: table.id,
                            anchorRow: existing.anchorRow,
                            anchorCol: existing.anchorCol,
                            extentRow: row,
                            extentCol: col
                        )
                        selectedCellRange = nextRange
                        if nextRange.isMultiCell {
                            editingCell = nil
                        }
                    } else {
                        isMultiSelectCellMode = false
                        selectedCellRange = VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col)
                        if isSel {
                            if isEditingThisCell, cell.isFormula == true, !table.isLocked {
                                formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
                            }
                            editingCell = VeritasTableCellSelection(tableID: table.id, row: row, col: col)
                        }
                    }
                }
            }
        }
        .modifier(TableCellAccessibility(
            table: table, cell: cell, displayed: displayed, calculation: formulaResults[table.id],
            editing: $editingCell, selection: $selectedCellRange, multiSelect: $isMultiSelectCellMode,
            focus: {
                onInteraction?()
                selectedTableID = table.id
            }, reopenFormula: {
                formulaDraft = TableFormulaDraft(documentID: documentID, table: table, cell: cell)
            }))
    }

    private func tableActionPill(table: VeritasTableObject) -> some View {
        HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Button {
                isMultiSelectCellMode = false
                editingCell = VeritasTableCellSelection(tableID: table.id, row: 0, col: 0)
            } label: {
                Label("Edit", systemImage: "pencil")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                isMultiSelectCellMode = true
                editingCell = nil
                if selectedCellRange?.tableID != table.id {
                    selectedCellRange = VeritasTableCellRange(
                        tableID: table.id,
                        anchorRow: 0,
                        anchorCol: 0,
                        customCells: [VeritasTableCellCoord(row: 0, col: 0)]
                    )
                }
            } label: {
                Label("Select", systemImage: "checklist")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: VeritasFloatingPillMetrics.minTap)
            }

            Menu {
                Section("Rows") {
                    Button {
                        mutateTable(tableID: table.id) { $0.insertRow(at: 0) }
                    } label: {
                        Label("Insert Row at Top", systemImage: "arrow.up.to.line")
                    }
                    Button {
                        mutateTable(tableID: table.id) { $0.addRow() }
                    } label: {
                        Label("Add Row at Bottom", systemImage: "arrow.down.to.line")
                    }
                    if table.rows > 1 {
                        Button(role: .destructive) {
                            mutateTable(tableID: table.id) { $0.removeRow(at: $0.rows - 1) }
                        } label: {
                            Label("Delete Bottom Row", systemImage: "minus.rectangle")
                        }
                    }
                }
                Section("Columns") {
                    Button {
                        mutateTable(tableID: table.id) { $0.insertColumn(at: 0) }
                    } label: {
                        Label("Insert Column Left", systemImage: "arrow.left.to.line")
                    }
                    Button {
                        mutateTable(tableID: table.id) { $0.addColumn() }
                    } label: {
                        Label("Add Column Right", systemImage: "arrow.right.to.line")
                    }
                    if table.columns > 1 {
                        Button(role: .destructive) {
                            mutateTable(tableID: table.id) { $0.removeColumn(at: $0.columns - 1) }
                        } label: {
                            Label("Delete Rightmost Column", systemImage: "minus.rectangle.portrait")
                        }
                    }
                }
            } label: {
                Label("Rows & Cols", systemImage: "tablecells")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(minHeight: VeritasFloatingPillMetrics.minTap)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            Button {
                guard let idx = document.tables.firstIndex(where: { $0.id == table.id && !$0.isLocked }) else { return }
                onPushUndo()
                var copy = document.tables[idx]
                copy.id = UUID()
                copy.rect.x += 24
                copy.rect.y += 24
                copy.rect = clampTableRect(copy.rect)
                document.tables.append(copy)
                selectedTableID = copy.id
                onSave()
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            Button(role: .destructive) {
                onPushUndo()
                document.tables.removeAll { $0.id == table.id }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedTableID = nil
                editingCell = nil
                selectedCellRange = nil
                isMultiSelectCellMode = false
                onSave()
            } label: {
                Image(systemName: "trash")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(.red)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            Button {
                selectedTableID = nil
                editingCell = nil
                selectedCellRange = nil
                isMultiSelectCellMode = false
            } label: {
                Text("Done")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 6)
                    .frame(minHeight: VeritasFloatingPillMetrics.minTap)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .fixedSize()
    }

    private func multiCellActionPill(table: VeritasTableObject, range rawRange: VeritasTableCellRange) -> some View {
        let range = rawRange.clamped(rows: table.rows, columns: table.columns)
        let tableID = table.id
        let selectedRowCount = range.selectedRows.count
        let selectedColCount = range.selectedColumns.count
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            selectionCommands(table, range: range)

            Button {
                isMultiSelectCellMode.toggle()
            } label: {
                Image(systemName: "checklist")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(isMultiSelectCellMode ? .white : palette.pillIcon)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .background(isMultiSelectCellMode ? palette.accentBlue : Color.clear, in: Circle())
            }
            .help("Tap unrelated individual cells to add or remove them")

            Button {
                showMultiCellFillPopover.toggle()
            } label: {
                Image(systemName: "paintbrush.fill")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            .popover(isPresented: $showMultiCellFillPopover) {
                VStack(spacing: 10) {
                    Text("Range Fill Color").font(.caption.weight(.semibold))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 6), spacing: 8) {
                        Button {
                            mutateTable(tableID: tableID) { VeritasTableRangeHelper.applyFill(nil, to: &$0, range: range) }
                            showMultiCellFillPopover = false
                        } label: {
                            Image(systemName: "nosign")
                                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .background(Color.secondary.opacity(0.15), in: Circle())
                        }
                        .buttonStyle(.plain)
                        ForEach(ToolbarToolStyleState.palette24Hex.prefix(23), id: \.self) { hex in
                            Button {
                                mutateTable(tableID: tableID) { VeritasTableRangeHelper.applyFill(ColorRGBA(hex: hex), to: &$0, range: range) }
                                showMultiCellFillPopover = false
                            } label: {
                                Circle()
                                    .fill(Color(rgba: ColorRGBA(hex: hex)))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }

            Button {
                mutateTable(tableID: tableID) { VeritasTableRangeHelper.toggleBold(in: &$0, range: range) }
            } label: {
                Image(systemName: "bold")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .bold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                mutateTable(tableID: tableID) { VeritasTableRangeHelper.cycleAlignment(in: &$0, range: range) }
            } label: {
                Image(systemName: "text.alignleft")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                _ = VeritasTableRangeHelper.copyTSV(from: table, range: range)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                pasteCells(table, range: range)
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                mutateTable(tableID: tableID) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
            } label: {
                Image(systemName: "eraser")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Menu {
                if table.rows > selectedRowCount {
                    Button(role: .destructive) {
                        mutateTable(tableID: tableID) { _ = VeritasTableRangeHelper.deleteSelectedRows(in: &$0, range: range) }
                        selectedCellRange = nil
                        isMultiSelectCellMode = false
                    } label: {
                        Label("Delete Selected Rows (\(selectedRowCount))", systemImage: "minus.rectangle")
                    }
                }
                if table.columns > selectedColCount {
                    Button(role: .destructive) {
                        mutateTable(tableID: tableID) { _ = VeritasTableRangeHelper.deleteSelectedColumns(in: &$0, range: range) }
                        selectedCellRange = nil
                        isMultiSelectCellMode = false
                    } label: {
                        Label("Delete Selected Columns (\(selectedColCount))", systemImage: "minus.rectangle.portrait")
                    }
                }
            } label: {
                Image(systemName: "tablecells.badge.ellipsis")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            .disabled(table.rows <= selectedRowCount && table.columns <= selectedColCount)

            Button {
                selectedCellRange = nil
                editingCell = nil
                isMultiSelectCellMode = false
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(palette.accentBlue)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .fixedSize()
    }

    private func pasteCells(_ table: VeritasTableObject, range: VeritasTableCellRange) {
        guard let current = document.tables.first(where: { $0.id == table.id }),
              current == table, !current.isLocked else { return }
        var updated = current
        VeritasTableRangeHelper.pasteClipboard(into: &updated, startingAt: range)
        guard updated != current else { return }
        editingCell = nil
        mutateTable(tableID: table.id, clampGeometry: false) { $0.cells = updated.cells }
    }

    private func selectionCommands(_ table: VeritasTableObject, range: VeritasTableCellRange) -> some View {
        TableSelectionMenu(table: table, range: range, startFormula: { cell in
            formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
        }) { updated in
            guard let current = document.tables.first(where: { $0.id == table.id }),
                  !current.isLocked, current.hasSameGrid(as: table) else { return }
            editingCell = nil
            selectedCellRange = nil
            isMultiSelectCellMode = false
            mutateTable(tableID: table.id, clampGeometry: false) { $0.applyGrid(from: updated) }
        }
    }

    private func cellFormattingPill(tableID: UUID, row: Int, col: Int) -> some View {
        let table = document.tables.first(where: { $0.id == tableID })
        let cell = table?.cell(row: row, col: col) ?? VeritasTableCell(row: row, col: col)
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            if let table {
                selectionCommands(table, range: VeritasTableCellRange(
                    tableID: tableID, anchorRow: row, anchorCol: col))
            }

            Button {
                showCellFillPopover.toggle()
            } label: {
                Circle()
                    .fill(cell.fillColor.map { Color(rgba: $0) } ?? Color.clear)
                    .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
            }
            .popover(isPresented: $showCellFillPopover) {
                VStack(spacing: 10) {
                    Text("Cell Fill Color").font(.caption.weight(.semibold))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 6), spacing: 8) {
                        Button {
                            mutateCell(tableID: tableID, row: row, col: col) { $0.fillColor = nil }
                            showCellFillPopover = false
                        } label: {
                            Image(systemName: "nosign")
                                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .background(Color.secondary.opacity(0.15), in: Circle())
                        }
                        .buttonStyle(.plain)
                        ForEach(ToolbarToolStyleState.palette24Hex.prefix(23), id: \.self) { hex in
                            Button {
                                mutateCell(tableID: tableID, row: row, col: col) { $0.fillColor = ColorRGBA(hex: hex) }
                            } label: {
                                Circle()
                                    .fill(Color(rgba: ColorRGBA(hex: hex)))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }

            HStack(spacing: 6) {
                Button("-") {
                    mutateCell(tableID: tableID, row: row, col: col) { $0.fontSize = max(9, $0.fontSize - 1) }
                }
                .frame(width: 26, height: 28)
                Text("\(Int(cell.fontSize.rounded()))")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 22)
                Button("+") {
                    mutateCell(tableID: tableID, row: row, col: col) { $0.fontSize = min(48, $0.fontSize + 1) }
                }
                .frame(width: 26, height: 28)
            }

            Menu {
                Button { mutateCell(tableID: tableID, row: row, col: col) { $0.isBold.toggle() } } label: {
                    Label("Bold", systemImage: cell.isBold ? "checkmark" : "bold")
                }
                Button { mutateCell(tableID: tableID, row: row, col: col) { $0.isItalic.toggle() } } label: {
                    Label("Italic", systemImage: cell.isItalic ? "checkmark" : "italic")
                }
                Button { mutateCell(tableID: tableID, row: row, col: col) { $0.isUnderline.toggle() } } label: {
                    Label("Underline", systemImage: cell.isUnderline ? "checkmark" : "underline")
                }
                Button { mutateCell(tableID: tableID, row: row, col: col) { $0.isStrikethrough.toggle() } } label: {
                    Label("Strikethrough", systemImage: cell.isStrikethrough ? "checkmark" : "strikethrough")
                }
                Divider()
                Menu("Alignment") {
                    Button { mutateCell(tableID: tableID, row: row, col: col) { $0.alignmentRaw = 0 } } label: {
                        Label("Left-aligned", systemImage: cell.alignmentRaw == 0 ? "checkmark" : "text.alignleft")
                    }
                    Button { mutateCell(tableID: tableID, row: row, col: col) { $0.alignmentRaw = 1 } } label: {
                        Label("Centered", systemImage: cell.alignmentRaw == 1 ? "checkmark" : "text.aligncenter")
                    }
                    Button { mutateCell(tableID: tableID, row: row, col: col) { $0.alignmentRaw = 2 } } label: {
                        Label("Right-aligned", systemImage: cell.alignmentRaw == 2 ? "checkmark" : "text.alignright")
                    }
                }
            } label: {
                Text("BIU")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .bold))
                    .frame(minWidth: 38, minHeight: 38)
            }

            Menu {
                Section("Row \(row + 1)") {
                    Button {
                        mutateTable(tableID: tableID) { $0.insertRow(at: row) }
                        editingCell = VeritasTableCellSelection(tableID: tableID, row: row + 1, col: col)
                    } label: {
                        Label("Insert Row Above", systemImage: "arrow.up.to.line")
                    }
                    Button {
                        mutateTable(tableID: tableID) { $0.insertRow(at: row + 1) }
                    } label: {
                        Label("Insert Row Below", systemImage: "arrow.down.to.line")
                    }
                    if (table?.rows ?? 1) > 1 {
                        Button(role: .destructive) {
                            mutateTable(tableID: tableID) { $0.removeRow(at: row) }
                            editingCell = nil
                            selectedCellRange = nil
                        } label: {
                            Label("Delete Row \(row + 1)", systemImage: "minus.rectangle")
                        }
                    }
                }
                Section("Column \(col + 1)") {
                    Button {
                        mutateTable(tableID: tableID) { $0.insertColumn(at: col) }
                        editingCell = VeritasTableCellSelection(tableID: tableID, row: row, col: col + 1)
                    } label: {
                        Label("Insert Column Left", systemImage: "arrow.left.to.line")
                    }
                    Button {
                        mutateTable(tableID: tableID) { $0.insertColumn(at: col + 1) }
                    } label: {
                        Label("Insert Column Right", systemImage: "arrow.right.to.line")
                    }
                    if (table?.columns ?? 1) > 1 {
                        Button(role: .destructive) {
                            mutateTable(tableID: tableID) { $0.removeColumn(at: col) }
                            editingCell = nil
                            selectedCellRange = nil
                        } label: {
                            Label("Delete Column \(col + 1)", systemImage: "minus.rectangle.portrait")
                        }
                    }
                }
            } label: {
                Label("Row/Col", systemImage: "tablecells")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .padding(.horizontal, 8)
                    .frame(minHeight: VeritasFloatingPillMetrics.minTap)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            Button {
                mutateCell(tableID: tableID, row: row, col: col) {
                    $0.text = ""
                    $0.isFormula = nil
                }
            } label: {
                Image(systemName: "eraser")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                isMultiSelectCellMode = true
                editingCell = nil
                selectedCellRange = VeritasTableCellRange(
                    tableID: tableID,
                    anchorRow: row,
                    anchorCol: col,
                    customCells: [VeritasTableCellCoord(row: row, col: col)]
                )
            } label: {
                Image(systemName: "checklist")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            .help("Select multiple individual cells")

            Button {
                selectedCellRange = nil
                editingCell = nil
                isMultiSelectCellMode = false
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(palette.accentBlue)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .fixedSize()
    }

    private func mutateTable(tableID: UUID, clampGeometry: Bool = true, transform: (inout VeritasTableObject) -> Void) {
        guard let idx = document.tables.firstIndex(where: { $0.id == tableID && !$0.isLocked }) else { return }
        onPushUndo()
        transform(&document.tables[idx])
        if clampGeometry { document.tables[idx].rect = clampTableRect(document.tables[idx].rect) }
        document.modifiedAt = Date()
        onSave()
    }

    private func mutateCell(tableID: UUID, row: Int, col: Int, transform: (inout VeritasTableCell) -> Void) {
        guard let idx = document.tables.firstIndex(where: { $0.id == tableID && !$0.isLocked }) else { return }
        guard (0..<document.tables[idx].rows).contains(row), (0..<document.tables[idx].columns).contains(col) else { return }
        onPushUndo()
        var cell = document.tables[idx].cell(row: row, col: col)
        transform(&cell)
        document.tables[idx].updateCell(cell)
        document.modifiedAt = Date()
        onSave()
    }
}

/// Reports the widest mind-map node action bar so its horizontal clamp can use the real width.
private struct MindMapActionBarWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Interactive canvas Mind Map renderer and node editor (cubic Bezier connectors + draggable topic bubbles).
public struct VeritasMindMapOverlayLayer: View {
    @Binding public var document: VeritasDocument
    public let viewport: CanvasViewportTransform
    public let palette: VeritasThemePalette
    public let isDarkPaper: Bool
    @Binding public var selectedNodeRef: VeritasMindMapNodeSelection?
    public var containerSize: CGSize = CGSize(width: 1024, height: 768)
    public var lassoShiftedMindMapIDs: Set<UUID> = []
    public var lassoDragTranslation: Vec2 = .zero
    public var coordinateSpaceName: String = "EditorCanvasSpace"
    public var onInteraction: (() -> Void)? = nil
    public let onPushUndo: () -> Void
    public let onSave: () -> Void

    @State private var dragStartPositions: [UUID: Vec2] = [:]
    @State private var descendantBasePositions: [UUID: [(id: UUID, pos: Vec2)]] = [:]
    @State private var activeNodeDrag: (mapID: UUID, nodeID: UUID, delta: Vec2, descendantIDs: Set<UUID>)? = nil
    @State private var editingNodeTitle = ""
    @State private var showEditNodeAlert = false
    @State private var showNodeColorPopover = false
    /// Measured width of the currently-selected node's floating action bar, used to clamp it to the
    /// pane edges by its *real* half-width (instead of a pane-width estimate that pinned it to center).
    @State private var nodeActionBarWidth: CGFloat = 0

    public init(
        document: Binding<VeritasDocument>,
        viewport: CanvasViewportTransform,
        palette: VeritasThemePalette,
        isDarkPaper: Bool,
        selectedNodeRef: Binding<VeritasMindMapNodeSelection?>,
        containerSize: CGSize = CGSize(width: 1024, height: 768),
        lassoShiftedMindMapIDs: Set<UUID> = [],
        lassoDragTranslation: Vec2 = .zero,
        coordinateSpaceName: String = "EditorCanvasSpace",
        onInteraction: (() -> Void)? = nil,
        onPushUndo: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        self._document = document
        self.viewport = viewport
        self.palette = palette
        self.isDarkPaper = isDarkPaper
        self._selectedNodeRef = selectedNodeRef
        self.containerSize = containerSize
        self.lassoShiftedMindMapIDs = lassoShiftedMindMapIDs
        self.lassoDragTranslation = lassoDragTranslation
        self.coordinateSpaceName = coordinateSpaceName
        self.onInteraction = onInteraction
        self.onPushUndo = onPushUndo
        self.onSave = onSave
    }

    private func displayedPosition(for node: VeritasMindMapNode, mapID: UUID, lassoDelta: Vec2) -> Vec2 {
        var pos = node.position + lassoDelta
        if let drag = activeNodeDrag,
           drag.mapID == mapID,
           (drag.nodeID == node.id || drag.descendantIDs.contains(node.id)) {
            pos = pos + drag.delta
        }
        return pos
    }

    public var body: some View {
        let visRect = viewport.visibleCanvasRect(viewSize: containerSize).insetBy(dx: -240, dy: -240)
        let preparedMaps: [(map: VeritasMindMapObject, visible: [VeritasMindMapNode], nodeByID: [UUID: VeritasMindMapNode], childCounts: [UUID: Int])] = document.mindMaps.map { map in
            let visible = visibleNodes(in: map)
            let nodeByID = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var counts: [UUID: Int] = [:]
            for n in map.nodes {
                if let pid = n.parentId { counts[pid, default: 0] += 1 }
            }
            return (map, visible, nodeByID, counts)
        }
        ZStack(alignment: .topLeading) {
            // Smooth cubic Bezier branch connectors
            Canvas { ctx, _ in
                for item in preparedMaps {
                    let map = item.map
                    let delta = lassoShiftedMindMapIDs.contains(map.id) ? lassoDragTranslation : .zero
                    for node in item.visible {
                        guard let pid = node.parentId, let parent = item.nodeByID[pid] else { continue }
                        let parentCanvas = displayedPosition(for: parent, mapID: map.id, lassoDelta: delta)
                        let nodeCanvas = displayedPosition(for: node, mapID: map.id, lassoDelta: delta)
                        let edgeMinX = min(parentCanvas.x, nodeCanvas.x)
                        let edgeMinY = min(parentCanvas.y, nodeCanvas.y)
                        let edgeBox = RectD(
                            x: edgeMinX,
                            y: edgeMinY,
                            width: max(1, abs(parentCanvas.x - nodeCanvas.x)),
                            height: max(1, abs(parentCanvas.y - nodeCanvas.y))
                        )
                        guard visRect.intersects(edgeBox) else { continue }
                        let p0 = viewport.canvasToView(parentCanvas)
                        let p1 = viewport.canvasToView(nodeCanvas)
                        let midX = (p0.x + p1.x) * 0.5
                        var path = Path()
                        path.move(to: p0)
                        path.addCurve(
                            to: p1,
                            control1: CGPoint(x: midX, y: p0.y),
                            control2: CGPoint(x: midX, y: p1.y)
                        )
                        ctx.stroke(
                            path,
                            with: .color(Color(rgba: node.color).opacity(0.85)),
                            style: StrokeStyle(lineWidth: 2.6 * viewport.zoom, lineCap: .round)
                        )
                    }
                }
            }
            .allowsHitTesting(false)

            // Interactive draggable node bubbles
            ForEach(preparedMaps, id: \.map.id) { item in
                let delta = lassoShiftedMindMapIDs.contains(item.map.id) ? lassoDragTranslation : .zero
                let visibleCulled = item.visible.filter { node in
                    if (selectedNodeRef?.mapID == item.map.id && selectedNodeRef?.nodeID == node.id)
                        || activeNodeDrag?.nodeID == node.id {
                        return true
                    }
                    let pos = displayedPosition(for: node, mapID: item.map.id, lassoDelta: delta)
                    return visRect.contains(pos)
                }
                ForEach(visibleCulled, id: \.id) { node in
                    mindMapNodeBubble(
                        map: item.map,
                        node: node,
                        childCount: item.childCounts[node.id] ?? 0
                    )
                }
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        .transaction { tx in
            if activeNodeDrag != nil { tx.animation = nil; tx.disablesAnimations = true }
        }
        .onDisappear {
            activeNodeDrag = nil
            dragStartPositions.removeAll()
            descendantBasePositions.removeAll()
        }
        .onPreferenceChange(MindMapActionBarWidthKey.self) { width in
            if abs(width - nodeActionBarWidth) > 0.5 { nodeActionBarWidth = width }
        }
        .alert("Edit Mind Map Topic", isPresented: $showEditNodeAlert) {
            TextField("Topic", text: $editingNodeTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let sel = selectedNodeRef,
                      let mIdx = document.mindMaps.firstIndex(where: { $0.id == sel.mapID }),
                      let nIdx = document.mindMaps[mIdx].nodes.firstIndex(where: { $0.id == sel.nodeID }) else { return }
                let clean = editingNodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { return }
                onPushUndo()
                document.mindMaps[mIdx].nodes[nIdx].text = clean
                document.modifiedAt = Date()
                onSave()
            }
        }
    }

    private func visibleNodes(in map: VeritasMindMapObject) -> [VeritasMindMapNode] {
        let byID = Dictionary(map.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func isHidden(_ node: VeritasMindMapNode) -> Bool {
            var cur = node.parentId
            var depth = 0
            while let pid = cur, let p = byID[pid], depth < 32 {
                if p.isCollapsed { return true }
                cur = p.parentId
                depth += 1
            }
            return false
        }
        return map.nodes.filter { !isHidden($0) }
    }

    @ViewBuilder
    private func mindMapNodeBubble(map: VeritasMindMapObject, node: VeritasMindMapNode, childCount: Int) -> some View {
        let isLassoSelected = lassoShiftedMindMapIDs.contains(map.id)
        let delta = isLassoSelected ? lassoDragTranslation : .zero
        let pos = viewport.canvasToView(displayedPosition(for: node, mapID: map.id, lassoDelta: delta))
        let isSel = (selectedNodeRef?.mapID == map.id && selectedNodeRef?.nodeID == node.id)
        let isRoot = (node.parentId == nil)
        let nodeColor = Color(rgba: node.color)
        let isBright = node.color.relativeLuminance > 0.68
        let nodeForeground: Color = isBright ? .black : .white
        let cornerR: CGFloat = node.shapeStyle == 0 ? 999 : (node.shapeStyle == 2 ? 999 : 12 * viewport.zoom)

        ZStack {
            HStack(spacing: 5 * viewport.zoom) {
                Text(node.text)
                    .font(.system(
                        size: max(0.5, (isRoot ? 15 : 13) * viewport.zoom),
                        weight: isRoot ? .bold : .semibold,
                        design: .rounded
                    ))
                    .foregroundStyle(nodeForeground)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if node.isCollapsed && childCount > 0 {
                    Text("+\(childCount)")
                        .font(.system(size: max(0.5, 11 * viewport.zoom), weight: .bold))
                        .padding(.horizontal, 5 * viewport.zoom)
                        .padding(.vertical, 2 * viewport.zoom)
                        .background(isBright ? Color.black.opacity(0.12) : Color.white.opacity(0.26), in: Capsule())
                        .foregroundStyle(nodeForeground)
                }
            }
            .padding(.horizontal, 14 * viewport.zoom)
            .padding(.vertical, 9 * viewport.zoom)
            .background(
                RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                    .fill(nodeColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                    .stroke(
                        isLassoSelected ? palette.accentBlue : (isSel ? Color.white : Color.black.opacity(0.18)),
                        lineWidth: (isLassoSelected || isSel) ? 2.5 : 1
                    )
            )
            .shadow(color: nodeColor.opacity(0.32), radius: isSel ? 8 : 4, y: 2)
            .onTapGesture(count: 2) {
                onInteraction?()
                selectedNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: node.id)
                editingNodeTitle = node.text
                showEditNodeAlert = true
            }
            .onTapGesture(count: 1) {
                onInteraction?()
                selectedNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: node.id)
            }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { val in
                        guard !map.isLocked else { return }
                        if dragStartPositions[node.id] == nil {
                            onInteraction?()
                            selectedNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: node.id)
                            onPushUndo()
                            dragStartPositions[node.id] = node.position
                            if node.isCollapsed,
                               let currentMap = document.mindMaps.first(where: { $0.id == map.id }) {
                                let descIDs = descendantNodeIDs(of: node.id, in: currentMap)
                                descendantBasePositions[node.id] = currentMap.nodes
                                    .filter { descIDs.contains($0.id) }
                                    .map { ($0.id, $0.position) }
                            }
                        }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let dy = Double(val.translation.height / viewport.zoom)
                        let descIDs = Set((descendantBasePositions[node.id] ?? []).map(\.id))
                        activeNodeDrag = (mapID: map.id, nodeID: node.id, delta: Vec2(dx, dy), descendantIDs: descIDs)
                    }
                    .onEnded { _ in
                        guard let base = dragStartPositions.removeValue(forKey: node.id) else {
                            descendantBasePositions.removeValue(forKey: node.id)
                            activeNodeDrag = nil
                            return
                        }
                        let descBases = descendantBasePositions.removeValue(forKey: node.id) ?? []
                        let finalDelta = activeNodeDrag?.delta ?? .zero
                        var updated = document
                        if let mIdx = updated.mindMaps.firstIndex(where: { $0.id == map.id }) {
                            if let nIdx = updated.mindMaps[mIdx].nodes.firstIndex(where: { $0.id == node.id }) {
                                updated.mindMaps[mIdx].nodes[nIdx].position = Vec2(base.x + finalDelta.x, base.y + finalDelta.y)
                            }
                            for entry in descBases {
                                if let dIdx = updated.mindMaps[mIdx].nodes.firstIndex(where: { $0.id == entry.id }) {
                                    updated.mindMaps[mIdx].nodes[dIdx].position = Vec2(entry.pos.x + finalDelta.x, entry.pos.y + finalDelta.y)
                                }
                            }
                        }
                        updated.modifiedAt = Date()
                        document = updated
                        activeNodeDrag = nil
                        onSave()
                    }
            )

            if isSel {
                // Clamp by the bar's *measured* half-width so it only shifts when it would clip past
                // the pane edges (a fixed pane-width estimate pinned it to the horizontal center).
                let halfW = nodeActionBarWidth > 0 ? nodeActionBarWidth * 0.5 : 150
                let upper = max(halfW, containerSize.width - halfW)
                let clampedX = min(max(pos.x, halfW), upper)
                nodeActionBar(map: map, node: node)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: MindMapActionBarWidthKey.self, value: proxy.size.width)
                        }
                    )
                    .offset(x: clampedX - pos.x, y: -(24 * viewport.zoom + 30))
            }
        }
        .position(pos)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
        .zIndex(isSel ? 100_006 : map.zOrder)
    }

    private func nodeActionBar(map: VeritasMindMapObject, node: VeritasMindMapNode) -> some View {
        HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Button {
                editingNodeTitle = node.text
                showEditNodeAlert = true
            } label: {
                Image(systemName: "pencil")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                addChildNode(mapID: map.id, parentNode: node)
            } label: {
                Label("Child", systemImage: "plus.circle")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }

            if node.parentId != nil {
                Button {
                    addSiblingNode(mapID: map.id, siblingOf: node)
                } label: {
                    Label("Sibling", systemImage: "arrow.branch")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
            }

            Button {
                showNodeColorPopover.toggle()
            } label: {
                Circle()
                    .fill(Color(rgba: node.color))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            .popover(isPresented: $showNodeColorPopover) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                        Button {
                            guard let mIdx = document.mindMaps.firstIndex(where: { $0.id == map.id }),
                                  let nIdx = document.mindMaps[mIdx].nodes.firstIndex(where: { $0.id == node.id }) else { return }
                            onPushUndo()
                            document.mindMaps[mIdx].nodes[nIdx].color = ColorRGBA(hex: hex)
                            onSave()
                            showNodeColorPopover = false
                        } label: {
                            Circle()
                                .fill(Color(rgba: ColorRGBA(hex: hex)))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }

            if map.nodes.contains(where: { $0.parentId == node.id }) {
                Button {
                    guard let mIdx = document.mindMaps.firstIndex(where: { $0.id == map.id }),
                          let nIdx = document.mindMaps[mIdx].nodes.firstIndex(where: { $0.id == node.id }) else { return }
                    onPushUndo()
                    document.mindMaps[mIdx].nodes[nIdx].isCollapsed.toggle()
                    onSave()
                } label: {
                    Image(systemName: node.isCollapsed ? "chevron.down.circle" : "chevron.up.circle")
                        .font(VeritasFloatingPillMetrics.iconFont)
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                }
            }

            Button(role: .destructive) {
                deleteNodeOrMap(mapID: map.id, nodeID: node.id)
            } label: {
                Image(systemName: "trash")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(.red)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                selectedNodeRef = nil
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(palette.accentBlue)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
        }
        .buttonStyle(.plain)
        .font(VeritasFloatingPillMetrics.iconFont)
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .fixedSize()
    }

    private func addChildNode(mapID: UUID, parentNode: VeritasMindMapNode) {
        guard let mIdx = document.mindMaps.firstIndex(where: { $0.id == mapID }) else { return }
        onPushUndo()
        document.mindMaps[mIdx].nodes = document.mindMaps[mIdx].nodes.map { n in
            var copy = n
            if copy.id == parentNode.id { copy.isCollapsed = false }
            return copy
        }
        let existingChildren = document.mindMaps[mIdx].nodes.filter { $0.parentId == parentNode.id }
        let rootPos = document.mindMaps[mIdx].nodes.first(where: { $0.parentId == nil })?.position ?? parentNode.position
        let goLeft = parentNode.position.x < rootPos.x - 10
        let dx = goLeft ? -160.0 : 160.0
        let dy = Double(existingChildren.count) * 56.0 - (existingChildren.isEmpty ? 0 : 28.0)
        let newNode = VeritasMindMapNode(
            parentId: parentNode.id,
            text: "Subtopic \(existingChildren.count + 1)",
            position: Vec2(parentNode.position.x + dx, parentNode.position.y + dy),
            color: parentNode.parentId == nil ? ColorRGBA(hex: "#009688") : parentNode.color
        )
        document.mindMaps[mIdx].nodes.append(newNode)
        selectedNodeRef = VeritasMindMapNodeSelection(mapID: mapID, nodeID: newNode.id)
        document.modifiedAt = Date()
        onSave()
    }

    private func addSiblingNode(mapID: UUID, siblingOf node: VeritasMindMapNode) {
        guard let pid = node.parentId,
              let mIdx = document.mindMaps.firstIndex(where: { $0.id == mapID }),
              let parent = document.mindMaps[mIdx].nodes.first(where: { $0.id == pid }) else { return }
        addChildNode(mapID: mapID, parentNode: parent)
    }

    private func deleteNodeOrMap(mapID: UUID, nodeID: UUID) {
        guard let mIdx = document.mindMaps.firstIndex(where: { $0.id == mapID }),
              let target = document.mindMaps[mIdx].nodes.first(where: { $0.id == nodeID }) else { return }
        onPushUndo()
        if target.parentId == nil {
            document.mindMaps.remove(at: mIdx)
            selectedNodeRef = nil
        } else {
            var toRemove: Set<UUID> = [nodeID]
            var changed = true
            while changed {
                changed = false
                for n in document.mindMaps[mIdx].nodes {
                    if let pid = n.parentId, toRemove.contains(pid), !toRemove.contains(n.id) {
                        toRemove.insert(n.id)
                        changed = true
                    }
                }
            }
            document.mindMaps[mIdx].nodes.removeAll { toRemove.contains($0.id) }
            selectedNodeRef = nil
        }
        document.modifiedAt = Date()
        onSave()
    }

    private func descendantNodeIDs(of rootID: UUID, in map: VeritasMindMapObject) -> Set<UUID> {
        var result: Set<UUID> = []
        var frontier: Set<UUID> = [rootID]
        while !frontier.isEmpty {
            var next: Set<UUID> = []
            for n in map.nodes {
                if let pid = n.parentId, frontier.contains(pid), !result.contains(n.id) {
                    result.insert(n.id)
                    next.insert(n.id)
                }
            }
            frontier = next
        }
        return result
    }
}
