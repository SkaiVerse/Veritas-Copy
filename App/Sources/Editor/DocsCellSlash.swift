import SwiftUI
import Foundation
import DocumentModel

/// Documented table-cell slash commands (8P.6 / P13 / C01–C13).
/// Strictly gated on `docsInput == true` inside Docs tables; never active in Handwritten Notes.
public enum DocsCellSlashCommand: String, CaseIterable, Identifiable, Sendable {
    case insertRowsAbove
    case insertRowsBelow
    case insertColumnsBefore
    case insertColumnsAfter
    case insertFormula
    case moveRowUp
    case moveRowDown
    case moveColumnLeft
    case moveColumnRight
    case deleteRow
    case deleteColumn
    case clearContent
    case clearStyling

    public var id: String { rawValue }

    public var code: String {
        switch self {
        case .insertRowsAbove: return "C01"
        case .insertRowsBelow: return "C02"
        case .insertColumnsBefore: return "C03"
        case .insertColumnsAfter: return "C04"
        case .insertFormula: return "C05"
        case .moveRowUp: return "C06"
        case .moveRowDown: return "C07"
        case .moveColumnLeft: return "C08"
        case .moveColumnRight: return "C09"
        case .deleteRow: return "C10"
        case .deleteColumn: return "C11"
        case .clearContent: return "C12"
        case .clearStyling: return "C13"
        }
    }

    public var title: String {
        switch self {
        case .insertRowsAbove: return "Insert rows above"
        case .insertRowsBelow: return "Insert rows below"
        case .insertColumnsBefore: return "Insert columns before"
        case .insertColumnsAfter: return "Insert columns after"
        case .insertFormula: return "Insert Formula"
        case .moveRowUp: return "Move row up"
        case .moveRowDown: return "Move row down"
        case .moveColumnLeft: return "Move column left"
        case .moveColumnRight: return "Move column right"
        case .deleteRow: return "Delete row"
        case .deleteColumn: return "Delete column"
        case .clearContent: return "Clear content"
        case .clearStyling: return "Clear styling"
        }
    }

    public var symbol: String {
        switch self {
        case .insertRowsAbove: return "arrow.up.to.line"
        case .insertRowsBelow: return "arrow.down.to.line"
        case .insertColumnsBefore: return "arrow.left.to.line"
        case .insertColumnsAfter: return "arrow.right.to.line"
        case .insertFormula: return "function"
        case .moveRowUp: return "arrow.up"
        case .moveRowDown: return "arrow.down"
        case .moveColumnLeft: return "arrow.left"
        case .moveColumnRight: return "arrow.right"
        case .deleteRow: return "minus.rectangle"
        case .deleteColumn: return "minus.rectangle.portrait"
        case .clearContent: return "delete.left"
        case .clearStyling: return "paintbrush.pointed"
        }
    }

    public var keywords: String {
        switch self {
        case .insertRowsAbove: return "ins insert row above"
        case .insertRowsBelow: return "ins insert row below"
        case .insertColumnsBefore: return "ins insert col column before"
        case .insertColumnsAfter: return "ins insert col column after"
        case .insertFormula: return "ins insert formula fx calc sum"
        case .moveRowUp: return "move row up"
        case .moveRowDown: return "move row down"
        case .moveColumnLeft: return "move col column left"
        case .moveColumnRight: return "move col column right"
        case .deleteRow: return "delete remove row"
        case .deleteColumn: return "delete remove col column"
        case .clearContent: return "clear content text value"
        case .clearStyling: return "clear style styling format"
        }
    }
}

public struct DocsCellSlashItem: Identifiable, Equatable, Sendable {
    public let command: DocsCellSlashCommand
    public let isEnabled: Bool
    public let disabledReason: String?
    public var id: String { command.id }
}

/// Extends the cell slash menu with the explicit-open `Page` creation route
/// while keeping `DocsCellSlashCommand.allCases` at its exact 13 stable codes (`C01`–`C13`).
public struct DocsCellSlashEntry: Identifiable, Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case command(DocsCellSlashCommand)
        case createPage
    }

    public let target: Target
    public let isEnabled: Bool
    public let disabledReason: String?

    public var id: String {
        switch target {
        case .command(let cmd): return cmd.id
        case .createPage: return "createPage"
        }
    }

    public var code: String {
        switch target {
        case .command(let cmd): return cmd.code
        case .createPage: return "page"
        }
    }

    public var title: String {
        switch target {
        case .command(let cmd): return cmd.title
        case .createPage: return "Page"
        }
    }

    public var symbol: String {
        switch target {
        case .command(let cmd): return cmd.symbol
        case .createPage: return "doc.badge.plus"
        }
    }

    public init(_ item: DocsCellSlashItem) {
        self.target = .command(item.command)
        self.isEnabled = item.isEnabled
        self.disabledReason = item.disabledReason
    }

    public init(target: Target, isEnabled: Bool, disabledReason: String? = nil) {
        self.target = target
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

public struct DocsCellSlashState: Equatable, Sendable {
    private let source: String
    public let slashLocation: Int
    public let matchLength: Int
    public let query: String

    public var range: NSRange { NSRange(location: slashLocation, length: matchLength) }

    /// Detects a transient cell slash command strictly at start-of-cell or after leading whitespace.
    /// Never hijacks formulas (`=A1/B1`), fractions (`1/2`), dates (`12/25/2026`), URLs, paths, `//`, or IME text.
    public static func detect(
        _ text: NSString,
        selection: NSRange,
        marked: Bool = false,
        readOnly: Bool = false
    ) -> DocsCellSlashState? {
        let end = selection.location
        guard !marked, !readOnly, selection.length == 0, end > 0, end <= text.length else { return nil }
        let trimmedStart = text.substring(with: NSRange(location: 0, length: end))
        if trimmedStart.trimmingCharacters(in: .whitespaces).hasPrefix("=") { return nil }
        guard let slashIdx = trimmedStart.firstIndex(of: "/") else { return nil }
        let beforeSlash = trimmedStart[..<slashIdx]
        guard beforeSlash.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let query = String(trimmedStart[trimmedStart.index(after: slashIdx)...])
        guard query.utf16.count <= 40,
              !query.contains("/"),
              !query.contains("\\"),
              !query.contains("\t"),
              !query.contains("\n"),
              !query.contains("\r") else { return nil }
        if query.rangeOfCharacter(from: .whitespaces) != nil {
            guard DocsCellSlashCommand.allCases.contains(where: { $0.title.lowercased().hasPrefix(query.lowercased()) }) else {
                return nil
            }
        }
        let slashLocation = end - query.utf16.count - 1
        return DocsCellSlashState(source: text as String, slashLocation: slashLocation, matchLength: query.utf16.count + 1, query: query)
    }

    public static func filtered(
        query: String,
        row: Int,
        col: Int,
        rows: Int,
        columns: Int
    ) -> [DocsCellSlashItem] {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.hasPrefix("/") { q.removeFirst() }
        // Preserve menu order within a tier, including disabled boundary rows.
        var exact: [DocsCellSlashCommand] = [], prefix: [DocsCellSlashCommand] = []
        var related: [DocsCellSlashCommand] = []
        for cmd in DocsCellSlashCommand.allCases {
            let code = cmd.code.lowercased(), title = cmd.title.lowercased()
            if q.isEmpty || code == q || title == q {
                exact.append(cmd)
            } else if code.hasPrefix(q) || title.hasPrefix(q) {
                prefix.append(cmd)
            } else if title.contains(q) || cmd.keywords.split(separator: " ").contains(where: { $0.hasPrefix(q) }) {
                related.append(cmd)
            }
        }
        let matched = exact + prefix + related
        return matched.map { cmd in
            let (enabled, reason) = availability(cmd, row: row, col: col, rows: rows, columns: columns)
            return DocsCellSlashItem(command: cmd, isEnabled: enabled, disabledReason: reason)
        }
    }

    /// Returns matching `C01`–`C13` commands plus the `Page` cell-creation route
    /// (matched by `page`, `subpage`, `child`, or `doc`, and excluded from `/ins`).
    public static func filteredEntries(
        query: String,
        row: Int,
        col: Int,
        rows: Int,
        columns: Int,
        canCreatePage: Bool = true,
        pageDisabledReason: String? = nil
    ) -> [DocsCellSlashEntry] {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.hasPrefix("/") { q.removeFirst() }
        var entries = filtered(query: query, row: row, col: col, rows: rows, columns: columns)
            .map(DocsCellSlashEntry.init)
        let pageKeywords = ["page", "subpage", "child", "doc"]
        let pageExact = q.isEmpty || q == "page"
        let pagePrefix = !pageExact && "page".hasPrefix(q)
        let pageRelated = !pageExact && !pagePrefix && pageKeywords.contains { $0.hasPrefix(q) }
        if pageExact || pagePrefix || pageRelated {
            let pageEntry = DocsCellSlashEntry(
                target: .createPage,
                isEnabled: canCreatePage,
                disabledReason: canCreatePage ? nil : pageDisabledReason
            )
            if !q.isEmpty && (pageExact || pagePrefix) {
                entries.insert(pageEntry, at: 0)
            } else {
                entries.append(pageEntry)
            }
        }
        return entries
    }

    private static func availability(
        _ cmd: DocsCellSlashCommand,
        row: Int,
        col: Int,
        rows: Int,
        columns: Int
    ) -> (Bool, String?) {
        switch cmd {
        case .moveRowUp: return row > 0 ? (true, nil) : (false, "At top row")
        case .moveRowDown: return row + 1 < rows ? (true, nil) : (false, "At bottom row")
        case .moveColumnLeft: return col > 0 ? (true, nil) : (false, "At left edge")
        case .moveColumnRight: return col + 1 < columns ? (true, nil) : (false, "At right edge")
        case .deleteRow: return rows > 1 ? (true, nil) : (false, "Minimum 1 row")
        case .deleteColumn: return columns > 1 ? (true, nil) : (false, "Minimum 1 column")
        default: return (true, nil)
        }
    }

    /// Removes only the transient slash token once committed; cancel/dismiss keeps literal cell text untouched.
    public static func strippedText(_ text: String, state: DocsCellSlashState) -> String {
        let ns = text as NSString
        guard state.slashLocation >= 0, NSMaxRange(state.range) <= ns.length else { return text }
        return ns.replacingCharacters(in: state.range, with: "")
    }

    /// Applies any C01–C13 operation through the existing table model (except C05 which opens `TableFormulaDraft`).
    public static func apply(
        _ command: DocsCellSlashCommand,
        to table: inout VeritasTableObject,
        row: Int,
        col: Int
    ) -> VeritasTableCellSelection? {
        guard !table.isLocked, (0..<table.rows).contains(row), (0..<table.columns).contains(col) else { return nil }
        switch command {
        case .insertRowsAbove:
            table.insertRow(at: row)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col)
        case .insertRowsBelow:
            table.insertRow(at: row + 1)
            return VeritasTableCellSelection(tableID: table.id, row: row + 1, col: col)
        case .insertColumnsBefore:
            table.insertColumn(at: col)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col)
        case .insertColumnsAfter:
            table.insertColumn(at: col + 1)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col + 1)
        case .insertFormula:
            return nil
        case .moveRowUp:
            guard row > 0 else { return nil }
            table.moveRow(from: row, to: row - 1)
            return VeritasTableCellSelection(tableID: table.id, row: row - 1, col: col)
        case .moveRowDown:
            guard row + 1 < table.rows else { return nil }
            table.moveRow(from: row, to: row + 1)
            return VeritasTableCellSelection(tableID: table.id, row: row + 1, col: col)
        case .moveColumnLeft:
            guard col > 0 else { return nil }
            table.moveColumn(from: col, to: col - 1)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col - 1)
        case .moveColumnRight:
            guard col + 1 < table.columns else { return nil }
            table.moveColumn(from: col, to: col + 1)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col + 1)
        case .deleteRow:
            guard table.rows > 1 else { return nil }
            table.removeRow(at: row)
            return VeritasTableCellSelection(tableID: table.id, row: min(row, table.rows - 1), col: col)
        case .deleteColumn:
            guard table.columns > 1 else { return nil }
            table.removeColumn(at: col)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: min(col, table.columns - 1))
        case .clearContent:
            let range = VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col)
            VeritasTableRangeHelper.clearCells(in: &table, range: range)
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col)
        case .clearStyling:
            table.clearFormatting { r, c in r == row && c == col }
            return VeritasTableCellSelection(tableID: table.id, row: row, col: col)
        }
    }
}

struct DocsCellSlashSession: Equatable {
    let documentID: UUID
    let tableID: UUID
    let cellID: UUID
    let row: Int
    let col: Int
    let revision: Int
    var state: DocsCellSlashState
    var highlight: Int = 0

    func formulaDraft(in table: VeritasTableObject) -> TableFormulaDraft? {
        guard accepts(.insertFormula, in: table) else { return nil }
        // Only strip the live token from the seed. Preserve any suffix and keep the original grid for Cancel.
        var seed = table.cell(row: row, col: col)
        seed.text = DocsCellSlashState.strippedText(seed.text, state: state)
            .trimmingCharacters(in: .whitespaces)
        return TableFormulaDraft(documentID: documentID, table: table, cell: seed)
    }

    func accepts(_ command: DocsCellSlashCommand, in table: VeritasTableObject) -> Bool {
        guard table.id == tableID, !table.isLocked,
              (0..<table.rows).contains(row), (0..<table.columns).contains(col) else { return false }
        let cell = table.cell(row: row, col: col)
        let text = cell.text as NSString
        guard cell.id == cellID, table.canEditCell(cell), cell.docsPageID == nil, cell.isFormula != true,
              DocsCellSlashState.detect(text, selection: NSRange(location: NSMaxRange(state.range), length: 0)) == state
        else { return false }
        return DocsCellSlashState.filtered(query: state.query, row: row, col: col,
                                           rows: table.rows, columns: table.columns)
            .contains { $0.command == command && $0.isEnabled }
    }
    func acceptsPage(in table: VeritasTableObject) -> Bool {
        guard table.id == tableID, !table.isLocked,
              (0..<table.rows).contains(row), (0..<table.columns).contains(col) else { return false }
        let cell = table.cell(row: row, col: col)
        let text = cell.text as NSString
        guard cell.id == cellID, table.canEditCell(cell), cell.docsPageID == nil,
              cell.isFormula != true, cell.spreadsheetFormula == nil,
              DocsCellSlashState.detect(text, selection: NSRange(location: NSMaxRange(state.range), length: 0)) == state
        else { return false }
        return DocsCellSlashState.filteredEntries(query: state.query, row: row, col: col,
                                                  rows: table.rows, columns: table.columns,
                                                  canCreatePage: true)
            .contains { $0.target == .createPage && $0.isEnabled }
    }
}

struct DocsCellSlashBar: View {
    let entries: [DocsCellSlashEntry]
    let query: String
    let highlight: Int
    let choose: (DocsCellSlashEntry) -> Void
    let close: () -> Void

    init(entries: [DocsCellSlashEntry], query: String, highlight: Int,
         choose: @escaping (DocsCellSlashEntry) -> Void, close: @escaping () -> Void) {
        self.entries = entries
        self.query = query
        self.highlight = highlight
        self.choose = choose
        self.close = close
    }

    init(items: [DocsCellSlashItem], query: String, highlight: Int,
         choose: @escaping (DocsCellSlashItem) -> Void, close: @escaping () -> Void) {
        self.entries = items.map(DocsCellSlashEntry.init)
        self.query = query
        self.highlight = highlight
        self.choose = { entry in
            if case .command(let cmd) = entry.target {
                choose(DocsCellSlashItem(command: cmd, isEnabled: entry.isEnabled, disabledReason: entry.disabledReason))
            }
        }
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("/\(query)").font(.caption.monospaced().weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss cell commands")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            if entries.isEmpty {
                Text("No matching cell commands")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 2) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            Button {
                                if entry.isEnabled { choose(entry) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: entry.symbol)
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 24, height: 24)
                                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                                    Text(entry.title)
                                        .font(.subheadline.weight(idx == highlight ? .semibold : .regular))
                                    Spacer(minLength: 4)
                                    if let reason = entry.disabledReason {
                                        Text(reason).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .foregroundStyle(entry.isEnabled ? .primary : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(idx == highlight && entry.isEnabled ? Color.accentColor.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!entry.isEnabled)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 220)
            }
        }
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.28)))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        .padding(.bottom, 8)
    }
}
