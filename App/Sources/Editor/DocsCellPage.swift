import SwiftUI
import UIKit
import DocumentModel

/// A projection of the ordinary Docs body, never a second editable copy.
struct DocsCellPages {
    struct Entry: Identifiable {
        let id: UUID
        let title: String
        let preview: String
        let inTable: Bool
        var flattened: String { preview.isEmpty ? title : title + " — " + preview }
    }

    private(set) var entries = [Entry]()
    private var byID = [UUID: Entry]()
    subscript(id: UUID) -> Entry? { byID[id] }

    init(_ note: VeritasDocument) {
        guard note.layoutMode == .textDocument, let blocks = note.textBlocks,
              blocks.contains(where: { $0.kind == .page }) else { return }
        let index = TextBlockIndex(note.richBodyPlainText, saved: blocks)
        guard blocks == index.blocks else { return }
        let source = note.richBodyPlainText as NSString
        func line(_ i: Int) -> String {
            source.substring(with: index.range(i)).trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\t", with: " ")
        }
        for i in blocks.indices where blocks[i].kind == .page {
            let title = line(i)
            var preview = ""
            var j = i + 1
            while j < blocks.count && blocks[j].depth > blocks[i].depth {
                preview = String(line(j).prefix(120))
                if !preview.isEmpty { break }
                j += 1
            }
            let entry = Entry(id: blocks[i].id, title: title.isEmpty ? "Page Title" : title,
                              preview: preview, inTable: blocks[i].isCellPage == true)
            entries.append(entry)
            byID[entry.id] = entry
        }
    }

    func display(_ cell: VeritasTableCell, calculation: TableCalculation) -> String {
        if let id = cell.docsPageID { return byID[id]?.flattened ?? cell.text }
        return calculation.display(cell)
    }

    static func replacesContent(_ old: VeritasTableObject, with grid: VeritasTableObject,
                                pages: [TableAddress: UUID]) -> Bool {
        old.cells.contains { cell in
            guard !cell.text.isEmpty || cell.isFormula == true || cell.docsPageID != nil ||
                    cell.spreadsheetFormula != nil else { return false }
            return pages[TableAddress(cell.row, cell.col)] != nil || grid.cell(row: cell.row, col: cell.col) != cell
        }
    }

    static func sync(_ note: inout VeritasDocument) {
        guard note.layoutMode == .textDocument,
              note.tables.contains(where: { $0.cells.contains { $0.docsPageID != nil } }) else { return }
        let pages = Self(note)
        for t in note.tables.indices {
            for c in note.tables[t].cells.indices {
                let cell = note.tables[t].cells[c]
                guard let id = cell.docsPageID, let page = pages[id], cell.text != page.title else { continue }
                note.tables[t].cells[c].text = page.title
            }
        }
    }
}

struct DocsCellOrigin {
    let table: UUID
    let cell: UUID
    let path: [UUID]

    func selection(in document: VeritasDocument, page: UUID) -> VeritasTableCellRange? {
        guard let grid = document.tables.first(where: { $0.id == table }),
              let target = grid.cells.first(where: { $0.id == cell && $0.docsPageID == page }) else { return nil }
        return .init(tableID: table, anchorRow: target.row, anchorCol: target.col)
    }

    func entryRoute(destination: UUID) -> DocsPageEntryRoute {
        .cellPage(parentID: path.last, destinationID: destination, tableID: table, cellID: cell, routePath: path)
    }
}

/// Work on a private body until its RTF, IDs, attachments and target cells all validate.
@MainActor
struct DocsCellPageEdit {
    var note: VeritasDocument
    var rich: NSAttributedString

    mutating func create(from cell: VeritasTableCell) throws -> (page: UUID, child: UUID) {
        guard cell.docsPageID == nil, cell.isFormula != true, cell.spreadsheetFormula == nil,
              note.layoutMode == .textDocument, var blocks = note.textBlocks,
              TextBlockIndex(rich.string, saved: blocks).blocks == blocks else { throw TextBlockError.stale }
        let lines = cell.text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        let heading = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let title = heading.isEmpty ? "Page Title" : heading
        let children = lines.count > 1 ? Array(lines.dropFirst()) : [""]
        var page = TextBlock(kind: .page)
        page.isCellPage = true
        blocks.append(page)
        let content = NSMutableAttributedString(attributedString: rich)
        content.append(NSAttributedString(string: "\n" + title, attributes: [.font: UIFont.boldSystemFont(ofSize: 22)]))
        let child = TextBlock(depth: 1)
        for (offset, line) in children.enumerated() {
            blocks.append(offset == 0 ? child : TextBlock(depth: 1))
            content.append(NSAttributedString(string: "\n" + line, attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
        }
        note.textBlocks = blocks
        rich = content
        return (page.id, child.id)
    }

    mutating func clone(_ source: UUID) throws -> UUID {
        let index = TextBlockIndex(rich.string, saved: note.textBlocks)
        guard note.textBlocks == index.blocks else { throw TextBlockError.stale }
        let plan = try TextBlockPlan(index, first: source, action: .duplicate, asCellPage: true)
        let result = try plan.render(rich, noteID: note.id, linkKey: .link) { text, _ in
            NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15.5)])
        }
        note = try plan.applying(to: note, rendered: result.string)
        rich = result
        return plan.destinationID
    }

    mutating func finish() throws -> VeritasDocument {
        guard let blocks = note.textBlocks, TextBlockIndex(rich.string, saved: blocks).blocks == blocks else {
            throw TextBlockError.cannotSave
        }
        return try TextBlockRTF.saving(rich, into: note)
    }
}

/// Never put page identifiers on the system clipboard or in a canvas formula payload.
@MainActor
enum DocsPageClipboard {
    struct Payload {
        let owner: UUID
        let generation: Int
        let origin: TableAddress
        let cells: [VeritasTableCell]
        var move: Bool
        var footprint: VeritasTableCellRange? = nil

        // A cut is a move only while its original cells remain cleared. Undo can
        // restore them without changing the system pasteboard generation.
        func canMove(in tables: [VeritasTableObject]) -> Bool {
            guard move, let source = footprint?.tableID,
                  let original = tables.first(where: { $0.id == source }) else { return false }
            let restored = Set(original.cells.compactMap { $0.docsPageID == nil ? nil : $0.id })
            return !cells.contains { cell in
                restored.contains(cell.id) ||
                (cell.row < original.rows && cell.col < original.columns &&
                    original.cell(row: cell.row, col: cell.col).docsPageID == cell.docsPageID)
            }
        }

        func completeTargets(in grid: VeritasTableObject, at range: VeritasTableCellRange) -> [TableAddress: UUID]? {
            guard !grid.isLocked, range.fits(grid), range.isRectangle else { return nil }
            if let footprint {
                let startRow = range.rowRange.lowerBound
                let startColumn = range.colRange.lowerBound
                guard startRow >= 0, startColumn >= 0,
                      footprint.rowRange.count <= grid.rows - startRow,
                      footprint.colRange.count <= grid.columns - startColumn else { return nil }
            }
            let result = targets(in: grid, at: range)
            return result.count == cells.count ? result : nil
        }

        func targets(in grid: VeritasTableObject, at range: VeritasTableCellRange) -> [TableAddress: UUID] {
            var pages = [TableAddress: UUID]()
            for source in cells {
                let row = range.rowRange.lowerBound + (source.row - origin.row)
                let col = range.colRange.lowerBound + (source.col - origin.col)
                guard (0..<grid.rows).contains(row), (0..<grid.columns).contains(col) else { continue }
                pages[TableAddress(row, col)] = source.docsPageID
            }
            return pages
        }
    }

    private static var saved: Payload?
    static func current(_ owner: UUID) -> Payload? {
        guard let saved, saved.owner == owner, saved.generation == UIPasteboard.general.changeCount else { return nil }
        return saved
    }
    static func consumed(_ payload: Payload) {
        if saved?.generation == payload.generation { saved?.move = false }
    }

    static func copy(_ table: VeritasTableObject, range: VeritasTableCellRange, owner: UUID, cut: Bool) {
        let cells = table.cells.filter { $0.docsPageID != nil && range.contains(row: $0.row, col: $0.col) }
        var literals = table
        for i in literals.cells.indices where literals.cells[i].docsPageID != nil {
            literals.cells[i].docsPageID = nil
        }
        _ = VeritasTableRangeHelper.copyTSV(from: literals, range: range, formulas: true)
        // The footprint belongs to the entire structured copy, even when
        // none of its cells point to pages. Never truncate a cut at the edge.
        saved = Payload(owner: owner, generation: UIPasteboard.general.changeCount,
            origin: TableAddress(range.rowRange.lowerBound, range.colRange.lowerBound), cells: cells, move: cut, footprint: range)
    }
}

/// Keep a blank page's title separate from the table until confirmation.
/// In particular, cancelling a slash request leaves the original command intact.
struct DocsCellTitleRequest: Identifiable {
    let id = UUID()
    let owner: UUID
    let revision: Int
    let table: VeritasTableObject
    let cell: VeritasTableCell

    func candidate(_ title: String, document: VeritasDocument, revision: Int,
                   selection: VeritasTableCellRange?) throws -> VeritasTableCell {
        guard document.id == owner, revision == self.revision, !table.isLocked,
              document.tables.first(where: { $0.id == table.id }) == table,
              let selection, selection.fits(table), selection.cellCount == 1,
              selection.contains(row: cell.row, col: cell.col),
              cell.text.isEmpty, cell.docsPageID == nil, cell.isFormula != true,
              cell.spreadsheetFormula == nil else { throw TextBlockError.stale }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.rangeOfCharacter(from: .newlines) == nil else { throw TextBlockError.emptyTitle }
        var result = cell
        result.text = name.isEmpty ? "Page Title" : name
        return result
    }
}

struct DocsCellTitleAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct DocsCellTitleEditor: View {
    let anchor: Anchor<CGRect>?
    let cancel: () -> Void
    let save: (String) throws -> Void
    @State private var text = ""
    @State private var focus = DocsInsertPanel.TitleFocus()
    @State private var failure: String?
    @State private var submitted = false

    private func close() {
        focus.releaseField()
        cancel()
    }

    private func confirm() {
        guard !submitted, focus.field?.markedTextRange == nil else { return }
        submitted = true
        focus.releaseField()
        do { try save(text) }
        catch {
            submitted = false
            failure = error.localizedDescription
            focus.field?.becomeFirstResponder()
        }
    }

    var body: some View {
        GeometryReader { pane in
            let rect = anchor.map { pane[$0] }
            let width = min(max(1, pane.size.width - 12), max(274, rect?.width ?? 0))
            let x = min(pane.size.width - width / 2, max(width / 2, rect?.midX ?? pane.size.width / 2))
            let y = min(max(40, pane.size.height - 54), max(40, rect?.midY ?? pane.size.height / 2))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        DocsInsertPanel.InputField(query: $text, accept: confirm, close: close,
                                                   titleFocus: focus, placeholder: "Page Title")
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Open the page to add content").font(.caption2)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Cancel page creation")
                    Button(action: confirm) { Image(systemName: "checkmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Create page").disabled(submitted)
                }
                if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            }
            .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 5)
            .frame(width: width).modifier(DocsToolSurface())
            .position(x: x, y: y)
        }
    }
}

struct DocsCellPreview: View {
    let entry: DocsCellPages.Entry?
    let fallback: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "doc.text").font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 26, height: 34)
                .background(.background, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry?.title ?? fallback).font(.subheadline.weight(.semibold))
                Text(entry?.preview ?? "Page unavailable").font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).truncationMode(.tail)
        }
        .padding(.trailing, 14)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Tap to select, tap again to open the page")
    }
}
