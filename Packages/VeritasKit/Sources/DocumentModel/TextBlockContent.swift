import Foundation

public enum TextBlockContent: Codable, Hashable, Sendable {
    case code(Language, String)
    case equation(String)
    case whiteboard(UUID)
    case pageBreak

    public enum Language: String, CaseIterable, Codable, Sendable {
        case plain = "Plain text", swift = "Swift", python = "Python", javascript = "JavaScript", json = "JSON", sql = "SQL"

        public var fence: String { self == .plain ? "" : rawValue.lowercased() }
        public enum Token: Equatable, Sendable { case keyword, number, string, comment }

        /// Lexical accents only. Work is bounded and ranges stay in NSString units.
        public func tokens(_ source: String) -> [(NSRange, Token)] {
            guard self != .plain, source.utf16.count <= 65536 else { return [] }
            let words: String
            let comment: String
            switch self {
            case .swift:
                words = "let var if else func struct enum case class return for in import guard try throw throws await async nil true false switch while public private static self"
                comment = #"//[^\r\n]*"#
            case .python:
                words = "True False None if else elif for in while def class return import from try except as with pass raise yield lambda and or not is async await"
                comment = "#[^\\r\\n]*"
            case .javascript:
                words = "var let const function return async await if else for of in while true false null undefined class this new try catch import export default"
                comment = #"//[^\r\n]*"#
            case .json:
                words = "true false null"
                comment = "(?!)"
            case .sql:
                words = "select insert update delete into from join where order group by having as on table create values count sum and or null distinct limit"
                comment = #"--[^\r\n]*"#
            case .plain: return []
            }
            let pattern = "(" + comment + #")|("(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')|(\b\d+(?:\.\d+)?\b)|\b("#
                + words.replacingOccurrences(of: " ", with: "|") + #")\b"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: self == .sql ? .caseInsensitive : []) else { return [] }
            var tokens: [(NSRange, Token)] = []
            regex.enumerateMatches(in: source, options: [.reportProgress],
                                   range: NSRange(location: 0, length: source.utf16.count)) { match, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                guard let match else { return }
                let kind: Token
                if match.range(at: 1).location != NSNotFound { kind = .comment }
                else if match.range(at: 2).location != NSNotFound { kind = .string }
                else if match.range(at: 3).location != NSNotFound { kind = .number }
                else { kind = .keyword }
                tokens.append((match.range, kind))
            }
            return Task.isCancelled ? [] : tokens
        }
    }

    public var title: String {
        switch self {
        case .code(let language, _): return language == .plain ? "Code" : language.rawValue + " code"
        case .equation: return "Equation"
        case .whiteboard: return "Whiteboard"
        case .pageBreak: return ""
        }
    }

    public var source: String {
        switch self {
        case .code(_, let value), .equation(let value): return value
        case .whiteboard(let id): return "Local whiteboard · " + id.uuidString
        case .pageBreak: return "[Page break]"
        }
    }

    public static func codeMarkdown(fence languageFence: String, source: String) -> String {
        let tick = "\u{60}"
        var longest = 2, run = 0
        for unit in source.utf8 {
            run = unit == 96 ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: tick, count: longest + 1)
        return fence + DocsCodeLanguage.sanitizedFence(languageFence) + "\n" + source + "\n" + fence
    }

    public var markdown: String {
        switch self {
        case .code(let language, let source):
            return Self.codeMarkdown(fence: language.fence, source: source)
        case .equation(let value): return "$$\n" + value + "\n$$"
        case .whiteboard: return source
        case .pageBreak: return "<!-- pagebreak -->"
        }
    }

    public var estimatedBytes: Int { source.utf8.count + 64 }
}

/// A bounded parser for offline display math. Unsupported commands are errors,
/// never silently dropped. Original input remains the editable and copyable value.
public enum TextEquation {
    public enum Grid: String, Sendable {
        case matrix, pmatrix, bmatrix, vmatrix
        case doubleBars = "Vmatrix"
        case aligned, cases
        case unnumbered = "align*"

        public var alignsPairs: Bool { self == .aligned || self == .unnumbered }
    }

    public indirect enum Node: Equatable, Sendable {
        case text(String), row([Node]), script(Node, Bool), fraction(Node, Node), root(Node)
        case indexedRoot(Node, Node)
        case grid(Grid, [[Node]])
    }
    public enum Issue: LocalizedError {
        case unsupported, incomplete, limit
        public var errorDescription: String? {
            switch self {
            case .unsupported: return "Unsupported TeX command. Showing source."
            case .incomplete: return "Check braces and missing arguments. Showing source."
            case .limit: return "This equation exceeds the preview limit. Showing source."
            }
        }
    }
    public static func parse(_ input: String) throws -> Node {
        guard input.utf16.count <= 1024 else { throw Issue.limit }
        let symbols = ["alpha":"α","beta":"β","gamma":"γ","delta":"δ","epsilon":"ε","theta":"θ",
                       "mu":"μ","lambda":"λ","pi":"π","rho":"ρ","phi":"φ","sigma":"σ","omega":"ω",
                       "Delta":"Δ","Omega":"Ω","Sigma":"Σ","sum":"∑","prod":"∏","int":"∫","infty":"∞",
                       "times":"×","cdot":"·","div":"÷","pm":"±","le":"≤","ge":"≥","leq":"≤","geq":"≥",
                       "neq":"≠","approx":"≈","to":"→","rightarrow":"→","partial":"∂","nabla":"∇",
                       "sin":"sin","cos":"cos","tan":"tan","log":"log","ln":"ln","lim":"lim"]
        let chars = Array(input)
        var cursor = 0
        func environment(_ depth: Int) throws -> Node {
            guard depth < 16 else { throw Issue.limit }
            guard cursor < chars.count, chars[cursor] == "{" else { throw Issue.incomplete }
            let start = cursor + 1
            cursor = start
            while cursor < chars.count && chars[cursor] != "}" { cursor += 1 }
            guard cursor < chars.count else { throw Issue.incomplete }
            guard let kind = Grid(rawValue: String(chars[start..<cursor])) else { throw Issue.unsupported }
            cursor += 1
            let end = Array("\\end{" + kind.rawValue + "}")
            var rows = [[Node]]()
            var cells = [Node]()
            var content = [Node]()
            while cursor < chars.count {
                if chars[cursor].isWhitespace { cursor += 1; continue }
                let finish = chars[cursor...].starts(with: end)
                let newRow = chars[cursor...].starts(with: ["\\", "\\"])
                if finish || newRow || chars[cursor] == "&" {
                    let omittedLeft = kind.alignsPairs && chars[cursor] == "&" && cells.isEmpty
                    guard !content.isEmpty || omittedLeft else { throw Issue.incomplete }
                    guard cells.count < 12 else { throw Issue.limit }
                    cells.append(.row(content))
                    content = []
                    if finish || newRow {
                        guard rows.count < 12 else { throw Issue.limit }
                        if kind.alignsPairs && cells.count != 2 { throw Issue.incomplete }
                        if kind == .cases && cells.count != 2 { throw Issue.incomplete }
                        if let first = rows.first, first.count != cells.count { throw Issue.incomplete }
                        rows.append(cells)
                        cells = []
                    }
                    if finish {
                        cursor += end.count
                        return .grid(kind, rows)
                    }
                    cursor += newRow ? 2 : 1
                } else {
                    content.append(try argument(depth))
                }
            }
            throw Issue.incomplete
        }

        func argument(_ depth: Int) throws -> Node {
            while cursor < chars.count, chars[cursor].isWhitespace { cursor += 1 }
            guard depth < 16 else { throw Issue.limit }
            guard cursor < chars.count, chars[cursor] != "}" else { throw Issue.incomplete }
            let c = chars[cursor]
            cursor += 1
            switch c {
            case "{":
                let row = try sequence(depth + 1)
                guard cursor < chars.count else { throw Issue.incomplete }
                cursor += 1
                return row
            case "\\":
                let start = cursor
                while cursor < chars.count, chars[cursor].isLetter { cursor += 1 }
                let name = String(chars[start..<cursor])
                if name == "begin" { return try environment(depth + 1) }
                if name == "text" {
                    guard cursor < chars.count, chars[cursor] == "{" else { throw Issue.incomplete }
                    cursor += 1
                    let start = cursor
                    while cursor < chars.count && chars[cursor] != "}" {
                        guard chars[cursor] != "{", chars[cursor] != "\\", !chars[cursor].isNewline else {
                            throw Issue.unsupported
                        }
                        cursor += 1
                    }
                    guard cursor < chars.count, cursor > start else { throw Issue.incomplete }
                    let text = String(chars[start..<cursor])
                    cursor += 1
                    return .text(text)
                }
                if name == "frac" { return .fraction(try argument(depth + 1), try argument(depth + 1)) }
                if name == "sqrt" {
                    while cursor < chars.count, chars[cursor].isWhitespace { cursor += 1 }
                    if cursor < chars.count, chars[cursor] == "[" {
                        cursor += 1
                        let degree = try sequence(depth + 1, until: "]")
                        guard cursor < chars.count, chars[cursor] == "]" else { throw Issue.incomplete }
                        cursor += 1
                        return .indexedRoot(degree, try argument(depth + 1))
                    }
                    return .root(try argument(depth + 1))
                }
                guard let value = symbols[name] else { throw Issue.unsupported }
                return .text(value)
            case "^", "_": return .script(try argument(depth + 1), c == "^")
            default: return .text(String(c))
            }
        }
        func sequence(_ depth: Int, until terminator: Character = "}") throws -> Node {
            var nodes: [Node] = []
            while cursor < chars.count && chars[cursor] != terminator {
                if chars[cursor].isWhitespace { cursor += 1; continue }
                nodes.append(try argument(depth))
            }
            guard !nodes.isEmpty else { throw Issue.incomplete }
            return .row(nodes)
        }
        let parsed = try sequence(0)
        guard cursor == chars.count else { throw Issue.incomplete }
        return parsed
    }
}
