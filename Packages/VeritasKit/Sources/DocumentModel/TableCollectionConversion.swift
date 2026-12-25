import Foundation

/// A conversion always reads one immutable grid. The library owns the resulting
/// records. The only possible note change is replacing this exact table with a link.
public struct TableCollectionSource: Identifiable, Sendable {
    public let id = UUID()
    public let noteID: UUID
    public let table: VeritasTableObject
    public let placement: CollectionPlacement?
    private let layout: CanvasLayoutMode

    public init(note: VeritasDocument, table: VeritasTableObject) {
        self.noteID = note.id
        self.table = table
        layout = note.layoutMode
        if layout == .textDocument {
            placement = table.isAnchored ? table.anchorCharIndex.map { .init(.text($0)) } : nil
        } else {
            placement = .at(Vec2(table.rect.midX, table.rect.midY), in: note)
        }
    }

    public func matches(_ note: VeritasDocument) -> Bool {
        guard note.id == noteID, note.layoutMode == layout, !table.isLocked,
              note.tables.first(where: { $0.id == table.id }) == table else { return false }
        return true
    }

    public func canReplace(in note: VeritasDocument) -> Bool {
        guard matches(note), let placement, placement.isValid, table.groupID == nil,
              !table.cells.contains(where: { $0.isFormula == true || $0.spreadsheetFormula != nil || $0.docsPageID != nil }),
              placement == Self(note: note, table: table).placement else { return false }
        if layout != .whiteboard && layout != .textDocument && note.pages.isEmpty { return false }
        return !note.shapes.contains { shape in
            [shape.startAttachment, shape.endAttachment].contains {
                $0?.targetKind == .table && $0?.targetID == table.id
            }
        }
    }

    /// Recheck after the asynchronous library write. Never replay a captured
    /// document over newer edits or remove another pane's table.
    public func replacingTable(in note: VeritasDocument, with item: VeritasCollection) throws -> VeritasDocument {
        guard canReplace(in: note), let view = item.views.first, item.deletedAt == nil,
              let index = note.tables.firstIndex(where: { $0.id == table.id }) else {
            throw CollectionPlacementError.stale
        }
        let link = CollectionReference(collectionID: item.id, viewID: view.id, placement: placement)
        var updated = note
        try updated.setCollectionReferences(note.collectionReferences + [link])
        updated.tables.remove(at: index)
        updated.modifiedAt = Date()
        return updated
    }
}

public enum TableCollectionError: LocalizedError {
    case invalidGrid, duplicateName, incompatible(String)

    public var errorDescription: String? {
        switch self {
        case .invalidGrid: return "Check the table dimensions and cell positions. Conversion supports up to 4,000 rows and 128 columns."
        case .duplicateName: return "Give every column a distinct, nonempty name."
        case .incompatible(let cell): return "Check \(cell) or change its column to Text to keep the original value."
        }
    }
}

/// A short preview uses exactly the same mapping as the final import. The
/// calculation uses raw numeric results, never a rounded display or Excel cache.
public struct TableCollectionConversion: Sendable {
    public struct Column: Identifiable, Sendable {
        public let id: Int
        public var name: String
        public var kind: CollectionField.Kind
        public let examples: [String]
    }

    /// Respect explicit headers. Otherwise suggest only distinct, nonempty text
    /// labels with a typed value underneath. Never infer from a formula row.
    public static func suggestsHeader(_ table: VeritasTableObject) -> Bool {
        if table.hasHeaderRow { return true }
        guard table.rows > 1, (1...128).contains(table.columns) else { return false }
        var names = Set<String>()
        var evidence = false
        for cell in table.cells where cell.row < 2 {
            let value = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if cell.row == 0 {
                guard cell.isFormula != true, !value.isEmpty, infer(.text(value)) == .text,
                      names.insert(value.lowercased()).inserted else { return false }
            } else if !value.isEmpty && infer(.text(value)) != .text { evidence = true }
        }
        return names.count == table.columns && evidence
    }

    public let columns: [Column]
    public let formulaCount: Int
    public let errorCount: Int
    public let recordCount: Int
    private let firstRow: Int
    private let calculation: TableCalculation

    public init(_ table: VeritasTableObject, header: Bool) throws {
        guard (1...4000).contains(table.rows), (1...128).contains(table.columns),
              table.cells.count <= table.rows * table.columns else { throw TableCollectionError.invalidGrid }
        var seen = Set<TableAddress>()
        for cell in table.cells {
            guard (0..<table.rows).contains(cell.row), (0..<table.columns).contains(cell.col),
                  seen.insert(.init(cell.row, cell.col)).inserted else { throw TableCollectionError.invalidGrid }
        }
        try Task.checkCancellation()
        let calc = TableCalculation(table)
        calculation = calc
        let start = header ? 1 : 0
        firstRow = start
        recordCount = table.rows - start
        formulaCount = table.cells.filter { $0.isFormula == true }.count
        var errors = 0
        var names = Set<String>()
        var result = [Column]()
        for col in 0..<table.columns {
            try Task.checkCancellation()
            let label = header ? calc.value(at: .init(0, col)).display.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let base = label.isEmpty ? "Column \(col + 1)" : label
            var name = base, suffix = 2
            while !names.insert(name.lowercased()).inserted {
                name = "\(base) \(suffix)"
                suffix += 1
            }
            var kind: CollectionField.Kind?
            var examples = [String]()
            for row in 0..<table.rows {
                let value = calc.value(at: .init(row, col))
                if case .error = value { errors += 1 }
                guard row >= start else { continue }
                if examples.count < 3 { examples.append(String(value.display.prefix(80))) }
                if case .text("") = value { continue }
                guard kind != .text else { continue }
                let candidate = Self.infer(value)
                kind = kind == nil || kind == candidate ? candidate : .text
            }
            result.append(Column(id: col, name: name, kind: kind ?? .text, examples: examples))
        }
        errorCount = errors
        columns = result
    }

    private static func infer(_ value: TableValue) -> CollectionField.Kind {
        switch value {
        case .number: return .number
        case .boolean: return .checkbox
        case .error, .pageTitle: return .text
        case .text(let text):
            guard text == text.trimmingCharacters(in: .whitespacesAndNewlines) else { return .text }
            if text.lowercased() == "true" || text.lowercased() == "false" { return .checkbox }
            if day(text) != nil { return .date }
            if (text.lowercased().hasPrefix("https://") || text.lowercased().hasPrefix("http://")),
               CollectionValue.url(text).matches(.url, choices: []) { return .url }
            // Do not guess that an identifier, phone number or long digit
            // sequence is a quantity. Require explicit opt-in for those.
            if text.utf8.count <= 17, text.filter(\.isNumber).count <= 15,
               text.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?$"#, options: .regularExpression) != nil {
                return .number
            }
            return .text
        }
    }

    private static func day(_ text: String) -> CollectionValue? {
        guard text.utf8.count == 10 else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        let value = CollectionValue.date(year: y, month: m, day: d)
        return value.matches(.date, choices: []) ? value : nil
    }

    private func convert(_ address: TableAddress, as kind: CollectionField.Kind) throws -> CollectionValue? {
        let raw = calculation.value(at: address)
        if case .text("") = raw { return nil }
        let text = raw.display
        switch kind {
        case .text: return .text(text)
        case .number:
            if case .number(let n) = raw, n.isFinite { return .number(n) }
            if let value = try? CollectionValue.numberInput(text, locale: Locale(identifier: "en_US_POSIX")) { return value }
        case .checkbox:
            if text.lowercased() == "true" { return .checkbox(true) }
            if text.lowercased() == "false" { return .checkbox(false) }
        case .date:
            if let value = Self.day(text) { return value }
        case .url:
            if CollectionValue.url(text).matches(.url, choices: []) { return .url(text) }
        default: break
        }
        throw TableCollectionError.incompatible(address.name)
    }

    private struct Options {
        var choices = [CollectionChoice]()
        private var ids = [String: UUID]()

        mutating func map(_ text: String, multiple: Bool, at address: TableAddress) throws -> CollectionValue? {
            if text.isEmpty { return nil }
            let tokens = multiple ? text.components(separatedBy: ",") : [text]
            var selected = [UUID]()
            var seen = Set<UUID>()
            for token in tokens {
                let label = token.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { throw TableCollectionError.incompatible(address.name) }
                let key = label.lowercased()
                let id: UUID
                if let existing = ids[key] {
                    id = existing
                } else {
                    let choice = CollectionChoice(name: label)
                    id = choice.id
                    choices.append(choice)
                    ids[key] = id
                }
                if seen.insert(id).inserted { selected.append(id) }
            }
            guard let first = selected.first else { return nil }
            return multiple ? .multipleChoice(selected) : .singleChoice(first)
        }
    }

    public func makeCollection(name: String, mapping: [Column]) throws -> VeritasCollection {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CollectionEditError.emptyName }
        guard mapping.map(\.id) == columns.map(\.id) else { throw TableCollectionError.invalidGrid }
        var names = Set<String>()
        var fields = try mapping.map { column -> CollectionField in
            let label = column.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, names.insert(label.lowercased()).inserted else { throw TableCollectionError.duplicateName }
            return CollectionField(name: label, kind: column.kind)
        }
        var options = fields.map { _ in Options() }
        var records = [CollectionRecord]()
        for row in firstRow..<(firstRow + recordCount) {
            try Task.checkCancellation()
            var record = CollectionRecord()
            for col in fields.indices {
                let field = fields[col]
                let address = TableAddress(row, col)
                if field.kind == .singleChoice || field.kind == .multipleChoice {
                    record.values[field.id] = try options[col].map(calculation.value(at: address).display,
                                                                  multiple: field.kind == .multipleChoice, at: address)
                } else {
                    record.values[field.id] = try convert(address, as: field.kind)
                }
            }
            records.append(record)
        }
        for index in fields.indices where fields[index].kind == .singleChoice || fields[index].kind == .multipleChoice {
            guard !options[index].choices.isEmpty else { throw CollectionEditError.invalidOptions }
            fields[index].choices = options[index].choices
        }
        let item = VeritasCollection(name: title, fields: fields, records: records)
        try item.validate()
        return item
    }
}
