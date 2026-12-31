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
