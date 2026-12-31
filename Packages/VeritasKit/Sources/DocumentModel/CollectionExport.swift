import Foundation

public enum CollectionExportError: LocalizedError {
    case unavailable, noFields, missingPage, rendering
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "This Collection or saved view is no longer available."
        case .noFields: return "Show at least one field before exporting this view."
        case .missingPage: return "Move the missing placement to a page before including it."
        case .rendering: return "The document could not be rendered. No file was saved."
        }
    }
}

/// Flatten a saved view without following relations, expanding hidden fields
/// or revealing record bodies through all-record summaries.
public struct CollectionExport: Sendable {
    public enum Scope: Sendable { case view(UUID), complete }
    public let title: String
    public let headings: [String]
    public let rows: [[String]]
    private let numeric: Set<Int>
    private let includesRecordBody: Bool
    private let fieldTypes: [String]
    private let completeRecordIDs: [UUID]

    public init(_ item: VeritasCollection, scope: Scope) throws {
        guard item.deletedAt == nil else { throw CollectionExportError.unavailable }
        try item.validate()
        let fields: [CollectionField]
        let order: [Int]
        let includeBody: Bool
        switch scope {
        case .view(let id):
            guard var view = item.views.first(where: { $0.id == id }) else { throw CollectionExportError.unavailable }
            view.configuration.summaries = []
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            guard !result.fields.isEmpty else { throw CollectionExportError.noFields }
            fields = result.fields
            title = "\(item.name) · \(view.name)"
            var seen = Set<UUID>()
            var indices = [Int]()
            for group in result.visibleGroups(in: view) {
                try Task.checkCancellation()
                for row in group.rows where seen.insert(row.id).inserted { indices.append(row.index) }
            }
            order = indices
            includeBody = false
        case .complete:
            fields = item.fields
            order = Array(item.records.indices)
            title = item.name
            includeBody = true
        }
        includesRecordBody = includeBody
        fieldTypes = fields.map { $0.kind.rawValue }
        completeRecordIDs = includeBody ? order.map { item.records[$0].id } : []
        headings = fields.map(\.name) + (includeBody ? ["Record page"] : [])
        numeric = Set(fields.indices.filter { fields[$0].kind == .number })
        let labels = Dictionary(uniqueKeysWithValues: fields.flatMap(\.choices).map { ($0.id, $0.name) })
        rows = try order.map { i in
            try Task.checkCancellation()
            let record = item.records[i]
            var row = fields.map { field -> String in
                guard let value = record.values[field.id] else { return "" }
                if !includeBody, case .relation(let links) = value { return "\(links.count) related records" }
                return value.readable(choices: labels)
            }
            if includeBody {
                if let note = record.docsBody?.document, let blocks = note.textBlocks {
                    let text = note.richBodyPlainText as NSString
                    let index = TextBlockIndex(note.richBodyPlainText, saved: blocks)
                    let lines = blocks.indices.map { i -> String in
                        let block = blocks[i]
                        if let content = block.content { return content.markdown }
                        let line = text.substring(with: index.range(i)).trimmingCharacters(in: .newlines)
                        return block.kind == .page ? "## " + line : line
                    }
                    row.append(lines.joined(separator: "\n"))
                } else {
                    row.append(record.pageText ?? "")
                }
            }
            return row
        }
    }

    public static func editable(_ item: VeritasCollection) throws -> Data {
        guard item.deletedAt == nil else { throw CollectionExportError.unavailable }
        try item.validate()
        return try JSONEncoder().encode(item)
    }

    public func csv() throws -> Data {
        func line(_ values: [String], header: Bool) -> String {
            values.enumerated().map { index, value in
                var safe = value
                if header || !numeric.contains(index),
                   let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first,
                   "=+-@".contains(first) {
                    safe = "'" + value
                }
                return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",") + "\r\n"
        }
        var result = line(headings, header: true)
        for row in rows {
            try Task.checkCancellation()
            result += line(row, header: false)
        }
        return Data(result.utf8)
    }

    public static func escapeMarkdown(_ text: String) -> String {
        var value = ""
        for c in text {
            if c.isNewline { value += "<br>" }
            else {
                if "\\\u{60}*_{}[]()<>#|!~&".contains(c) { value.append("\\") }
                value.append(c)
            }
        }
        return value
    }

    public func markdown() throws -> Data {
        func line(_ values: [String]) -> String {
            "| " + values.map(Self.escapeMarkdown).joined(separator: " | ") + " |\n"
        }
        var result = "# " + Self.escapeMarkdown(title) + "\n\n" + line(headings)
        result += line(Array(repeating: "---", count: headings.count))
        for row in rows {
            try Task.checkCancellation()
            result += line(row)
        }
        return Data(result.utf8)
    }

    public struct MarkdownRecord: Sendable {
        public let filename: String
        public let data: Data
    }

    /// Use only the rows already projected for this export. An ordered list of
    /// name/value pairs keeps repeated field names distinct and never treats
    /// strings such as dates, numbers, YAML markers or newlines as instructions.
    public func markdownRecords(includeProperties: Bool) throws -> [MarkdownRecord] {
        guard !rows.isEmpty, rows.count <= 1000 else { throw CollectionExportError.rendering }
        let count = headings.count - (includesRecordBody ? 1 : 0)
        guard count > 0 || includesRecordBody else { throw CollectionExportError.noFields }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var total = 0
        return try rows.enumerated().map { offset, row in
            try Task.checkCancellation()
            guard row.count == headings.count else { throw CollectionExportError.rendering }
            let values = zip(headings.prefix(count), row.prefix(count))
            var text = ""
            if includeProperties {
                let fields = values.map { ["name": $0.0, "value": $0.1] }
                let json = String(decoding: try encoder.encode(fields), as: UTF8.self)
                    .replacingOccurrences(of: "\u{0085}", with: "\\u0085")
                    .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                    .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
                // The type vector follows the projected properties in order.
                // A saved view must not disclose stable private record IDs.
                let types = String(decoding: try encoder.encode(fieldTypes), as: UTF8.self)
                text = "---\nproperties: " + json + "\nfieldTypes: " + types + "\n"
                if includesRecordBody {
                    text += "recordID: \"" + completeRecordIDs[offset].uuidString + "\"\n"
                }
                text += "---\n\n"
            }
            let heading = count == 0 || row[0].isEmpty ? "Record \(offset + 1)" : row[0]
            text += "# " + Self.escapeMarkdown(heading) + "\n"
            if !includeProperties {
                for (name, value) in values {
                    text += "\n**" + Self.escapeMarkdown(name) + "** " + Self.escapeMarkdown(value) + "\n"
                }
            }
            if includesRecordBody, let body = row.last, !body.isEmpty { text += "\n" + body + "\n" }
            let data = Data(text.utf8)
            guard data.count <= 8 * 1024 * 1024, data.count <= 64 * 1024 * 1024 - total else {
                throw CollectionExportError.rendering
            }
            total += data.count
            let filename = String(format: "Record-%04d.md", offset + 1)
            return MarkdownRecord(filename: filename, data: data)
        }
    }

    public func readableText() throws -> String {
        var output = title + "\n\n" + headings.joined(separator: " · ") + "\n"
        for (i, row) in rows.enumerated() {
            try Task.checkCancellation()
            output += "\n\(i + 1).\n"
            for (label, value) in zip(headings, row) {
                output += "\(label): \(value)\n"
            }
        }
        return output
    }
}
