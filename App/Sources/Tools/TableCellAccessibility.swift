import SwiftUI
import DocumentModel

/// The visual grid uses touch overlays. Give each non-editing cell a single
/// accessible element and expose range operations without a modifier key or drag.
struct TableCellAccessibility: ViewModifier {
    let table: VeritasTableObject
    let cell: VeritasTableCell
    let displayed: String
    let calculation: TableCalculation?
    @Binding var editing: VeritasTableCellSelection?
    @Binding var selection: VeritasTableCellRange?
    @Binding var multiSelect: Bool
    let focus: () -> Void
    let reopenFormula: () -> Void

    private var target: VeritasTableCellSelection {
        VeritasTableCellSelection(tableID: table.id, row: cell.row, col: cell.col)
    }

    private var current: VeritasTableCellRange? {
        selection?.tableID == table.id ? selection : nil
    }

    private var selected: Bool {
        current?.contains(row: cell.row, col: cell.col) == true
    }

    private func choose(_ range: VeritasTableCellRange?) {
        focus()
        editing = nil
        multiSelect = range != nil
        selection = range
    }

    private func select(_ row: Int, _ col: Int, to endRow: Int, _ endCol: Int) {
        choose(VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col,
                                     extentRow: endRow, extentCol: endCol)
            .clamped(rows: table.rows, columns: table.columns))
    }

    @ViewBuilder func body(content: Content) -> some View {
        let label = table.accessibleCellLabel(cell, calculation: calculation)
        let value = table.accessibleCellValue(cell, displayed: displayed)
        if editing == target && cell.isFormula != true && !table.isLocked {
            // Preserve UITextView's native text, caret, rotor and keyboard actions.
            content
        } else if table.isLocked {
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityValue(value)
                .accessibilityAddTraits(.isStaticText)
        } else {
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityValue(value)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(cell.isFormula == true ? "Edit formula" : "Edit cell")
                .accessibilityAction {
                    focus()
                    multiSelect = false
                    selection = VeritasTableCellRange(tableID: table.id, anchorRow: cell.row, anchorCol: cell.col)
                    if editing == target && cell.isFormula == true { reopenFormula() }
                    editing = target
                }
                .accessibilityAction(named: "Select cell") {
                    select(cell.row, cell.col, to: cell.row, cell.col)
                }
                .accessibilityAction(named: "Select row") {
                    select(cell.row, 0, to: cell.row, table.columns - 1)
                }
                .accessibilityAction(named: "Select column") {
                    select(0, cell.col, to: table.rows - 1, cell.col)
                }
                .accessibilityAction(named: "Extend selection here") {
                    select(current?.anchorRow ?? cell.row, current?.anchorCol ?? cell.col,
                           to: cell.row, cell.col)
                }
                .accessibilityAction(named: Text(selected ? "Remove from selection" : "Add to selection")) {
                    if let current {
                        choose(current.togglingCell(row: cell.row, col: cell.col))
                    } else {
                        select(cell.row, cell.col, to: cell.row, cell.col)
                    }
                }
        }
    }
}
