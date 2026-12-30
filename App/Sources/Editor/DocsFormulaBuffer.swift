import Foundation
import DocumentModel

/// A pick always replaces the same original selection, including when that
/// selection contained a token. UIKit selection offsets are UTF-16.
struct DocsFormulaBuffer: Equatable {
    struct Pick: Equatable {
        let original: String
        let selection: NSRange
        var members: [TableAddress] = []
        var end: TableAddress?

        func contains(_ cell: TableAddress) -> Bool {
            guard let a = members.first, let b = end else { return members.contains(cell) }
            return (min(a.row, b.row)...max(a.row, b.row)).contains(cell.row)
                && (min(a.col, b.col)...max(a.col, b.col)).contains(cell.col)
        }

        var token: String {
            guard let a = members.first, let b = end, a != b else {
                return members.map(\.name).joined(separator: ",")
            }
            let low = TableAddress(min(a.row, b.row), min(a.col, b.col))
            let high = TableAddress(max(a.row, b.row), max(a.col, b.col))
            return low.name + ":" + high.name
        }
    }

    private(set) var source: String
    private(set) var selection: NSRange
    private(set) var pick: Pick?
    private(set) var mode: DocsPickMode = .normal
    private(set) var hint: String?

    init(_ source: String) {
        self.source = source
        selection = NSRange(location: source.utf16.count, length: 0)
    }

    mutating func edit(_ text: String, selection range: NSRange) {
        guard Range(range, in: text) != nil, text != source || range != selection else { return }
        source = text
        selection = range
        pick = nil
        hint = nil
    }

    private var beforeCaret: String { (source as NSString).substring(to: selection.location) }
    var word: String {
        guard selection.length == 0 else { return "" }
        return String(beforeCaret.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
    }
    var offersCompletion: Bool {
        guard selection.length == 0, source.utf8.count <= 4096 else { return false }
        let state = Self.context(beforeCaret)
        guard state.valid, !state.quoted else { return false }
        let suffix = (source as NSString).substring(from: selection.location)
        if let next = suffix.first, next.isLetter || next.isNumber || next == "_" || next == "(" {
            return false
        }
        return true
    }

    var expectsArgument: Bool { beforeCaret.trimmingCharacters(in: .whitespacesAndNewlines).last == "(" }

    mutating func insert(_ text: String, completing name: String? = nil) {
        var range = selection
        if let name, name.uppercased().hasPrefix(word.uppercased()), range.location >= word.utf16.count {
            range.length += word.utf16.count
            range.location -= word.utf16.count
        }
        let leading = range.location == 0 && !text.hasPrefix("=") ? "=" : ""
        replace(source, at: range, with: leading + text)
        pick = nil
        hint = nil
        mode = .normal
    }

    private mutating func replace(_ text: String, at span: NSRange, with value: String) {
        source = (text as NSString).replacingCharacters(in: span, with: value)
        selection = NSRange(location: span.location + value.utf16.count, length: 0)
    }

    mutating func choose(_ next: DocsPickMode) {
        mode = next
        hint = nil
    }

    /// Doubled quotes toggle twice, leaving commas and parentheses inside
    /// literals inert. Only direct arguments of variadic functions accept lists.
    private static func context(_ text: String) -> (stack: [String], quoted: Bool, valid: Bool) {
        var stack = [String](), token = ""
        var quoted = false
        for ch in text {
            if ch == "\"" { quoted.toggle(); token = ""; continue }
            if quoted { continue }
            if ch.isLetter || ch.isNumber || ch == "_" { token.append(ch); continue }
            if ch.isWhitespace { continue }
            if ch == "(" { stack.append(token.uppercased()) }
            if ch == ")", stack.popLast() == nil { return ([], false, false) }
            token = ""
        }
        return (stack, quoted, true)
    }

    /// A candidate only. The UI offers it after a successful engine evaluation.
    var closedCandidate: String? {
        guard selection.location == source.utf16.count, selection.length == 0,
              source.utf8.count <= 4096 else { return nil }
        let state = Self.context(source)
        guard state.valid, !state.quoted, (1...31).contains(state.stack.count) else { return nil }
        return source + String(repeating: ")", count: state.stack.count)
    }

    mutating func select(_ cell: TableAddress, dragStart: TableAddress? = nil) {
        var span = pick ?? Pick(original: source, selection: selection)
        let raw = span.original as NSString
        let left = raw.substring(to: span.selection.location)
        let right = raw.substring(from: NSMaxRange(span.selection))
        let state = Self.context(left)
        let before = left.trimmingCharacters(in: .whitespacesAndNewlines).last
        let after = right.trimmingCharacters(in: .whitespacesAndNewlines).first
        guard state.valid, !state.quoted, !Self.context(raw.substring(to: NSMaxRange(span.selection))).quoted,
              before.map({ "=+-*/^&<>,(:".contains($0) }) ?? true,
              after.map({ "+-*/^&<>=,):".contains($0) }) ?? true else {
            hint = "Select a reference or place the caret after an operator"
            return
        }
        switch mode {
        case .normal:
            span.members = [cell]
            span.end = nil
        case .range:
            if let dragStart { span.members = [dragStart] }
            if span.members.isEmpty { span.members = [cell] }
            span.members = Array(span.members.prefix(1))
            span.end = cell
        case .cells:
            let allowed = ["SUM", "PRODUCT", "MIN", "MAX", "COUNT", "COUNTA", "AVERAGE", "MEDIAN", "MODE"]
            guard allowed.contains(state.stack.last ?? ""), before == "(" || before == ",",
                  after == nil || after == "," || after == ")" else {
                hint = "Choose a function such as SUM first"
                return
            }
            if span.end != nil, span.end != span.members.first { span.members = [] }
            span.end = nil
            if let index = span.members.firstIndex(of: cell) {
                span.members.remove(at: index)
            } else { span.members.append(cell) }
        }
        hint = nil
        if span.members.isEmpty {
            source = span.original
            selection = span.selection
            pick = nil
        } else {
            let token = (left.isEmpty ? "=" : "") + span.token
            replace(span.original, at: span.selection, with: token)
            pick = span
        }
    }
}
