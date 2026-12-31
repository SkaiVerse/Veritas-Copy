import Foundation

/// Pure-Foundation Markdown importer for deliberate editable Docs conversion (`D04.4`).
/// Never touches the network, never reads relative local asset paths from disk, and
/// keeps unsupported syntax (HTML, relative links, missing images, unclosed fences)
/// visible as literal text with concise warnings.
public struct ParsedMarkdownDocument: Equatable, Sendable {
    public struct InlineRun: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        public var code: Bool
        public var strikethrough: Bool
        public var linkURL: String?

        public init(
            text: String,
            bold: Bool = false,
            italic: Bool = false,
            code: Bool = false,
            strikethrough: Bool = false,
            linkURL: String? = nil
        ) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.code = code
            self.strikethrough = strikethrough
            self.linkURL = linkURL
        }
    }

    public enum Block: Equatable, Sendable {
        case heading(level: Int, runs: [InlineRun])
        case paragraph(runs: [InlineRun])
        case listItem(ordered: Bool, depth: Int, isTask: Bool?, runs: [InlineRun])
        case blockquote(runs: [InlineRun])
        case codeBlock(languageID: String?, source: String, unclosed: Bool)
        case equationBlock(source: String, unclosed: Bool)
        case table(headers: [String], rows: [[String]])
        case divider
        case pageBreak
    }

    public var title: String?
    public var blocks: [Block]
    public var warnings: [String]

    public var headingCount: Int {
        blocks.reduce(0) { if case .heading = $1 { return $0 + 1 }; return $0 }
    }
    public var taskCount: Int {
        blocks.reduce(0) { if case .listItem(_, _, let t, _) = $1, t != nil { return $0 + 1 }; return $0 }
    }
    public var codeBlockCount: Int {
        blocks.reduce(0) { if case .codeBlock = $1 { return $0 + 1 }; return $0 }
    }
    public var equationBlockCount: Int {
        blocks.reduce(0) { if case .equationBlock = $1 { return $0 + 1 }; return $0 }
    }
    public var pageBreakCount: Int {
        blocks.reduce(0) { if case .pageBreak = $1 { return $0 + 1 }; return $0 }
    }
    public var tableCount: Int {
        blocks.reduce(0) { if case .table = $1 { return $0 + 1 }; return $0 }
    }

    public init(title: String? = nil, blocks: [Block] = [], warnings: [String] = []) {
        self.title = title
        self.blocks = blocks
        self.warnings = warnings
    }
}

public enum MarkdownImporter {
    // A short ragged row still allocates one model cell per header column.
    public static let maxGridCells = 20_000
    public static let maxBlocks = 20_000
    public static let maxInlineRuns = 65_536
    private static let maxSourceLines = 131_072
    public static let maxFileBytes = 8 * 1024 * 1024
    public enum Limit: LocalizedError {
        case file, grid, structure
        public var errorDescription: String? {
            switch self {
            case .file: return "Split this Markdown file into files of at most 8 MiB before importing."
            case .structure: return "Split this Markdown into smaller files before importing. The document has too many lines, blocks or formatting runs."
            case .grid: return "Split the tables across files. Each file can contain up to 20,000 cells including headers and blank cells."
            }
        }
    }

    public static let supportedExtensions: Set<String> = ["md", "markdown"]

    public static func isMarkdownExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func parse(data: Data, fallbackTitle: String? = nil) throws -> ParsedMarkdownDocument {
        guard data.count <= maxFileBytes else { throw Limit.file }
        try Task.checkCancellation()
        guard !data.isEmpty else {
            throw FileParseError.corruptFile("empty Markdown file")
        }
        // A lone NUL can make a short binary payload look like BOM-less UTF-16
        // to the shared text importer. Require repeated padding on one byte parity
        // before decoding unmarked Markdown, while leaving TXT and CSV unchanged.
        if !data.starts(with: [0xFF, 0xFE]) && !data.starts(with: [0xFE, 0xFF]) {
            var evenZeros = 0
            var oddZeros = 0
            for (offset, byte) in data.prefix(4096).enumerated() where byte == 0 {
                if offset.isMultiple(of: 2) { evenZeros += 1 } else { oddZeros += 1 }
                if evenZeros >= 2 || oddZeros >= 2 { break }
            }
            if evenZeros + oddZeros > 0 && max(evenZeros, oddZeros) < 2 {
                throw FileParseError.corruptFile("ambiguous Markdown encoding. Save as UTF-8 or UTF-16 with a byte order mark")
            }
        }
        let text = try PlainTextImporter.decodeText(data)
        if text.unicodeScalars.contains(where: { $0.value == 0 }) {
            throw FileParseError.corruptFile("binary data in Markdown file")
        }
        return try parseBody(text, fallbackTitle: fallbackTitle)
    }

    public static func parse(text rawText: String, fallbackTitle: String? = nil) -> ParsedMarkdownDocument {
        do {
            return try parseBody(rawText, fallbackTitle: fallbackTitle)
        } catch {
            // Nonthrowing text callers must retain all input, even above the grid limit.
            return ParsedMarkdownDocument(title: fallbackTitle, blocks: [.paragraph(runs: [.init(text: rawText)])],
                                          warnings: [error.localizedDescription])
        }
    }

    private static func parseBody(_ rawText: String, fallbackTitle: String?) throws -> ParsedMarkdownDocument {
        var remaining = maxGridCells
        func reserveRow(_ columns: Int) throws {
            guard columns <= remaining else { throw Limit.grid }
            remaining -= columns
        }
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var sourceLines = 1
        for (offset, byte) in normalized.utf8.enumerated() {
            if offset.isMultiple(of: 4096) { try Task.checkCancellation() }
            if byte == 10 {
                sourceLines += 1
                guard sourceLines <= maxSourceLines else { throw Limit.structure }
            }
        }
        let lines = normalized.components(separatedBy: "\n")
        var runBudget = maxInlineRuns
        var blocks: [ParsedMarkdownDocument.Block] = []
        var warnings: [String] = []
        var seenWarnings = Set<String>()
        func warn(_ message: String) {
            if seenWarnings.insert(message).inserted { warnings.append(message) }
        }

        var title: String? = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        if title?.isEmpty == true { title = nil }
        var i = 0

        // Preserve leading YAML frontmatter literally with a concise warning.
        if lines.first == "---", let closeIdx = lines.dropFirst().firstIndex(of: "---") {
            // Keep literal metadata aligned with TextBlockIndex. A single
            // multiline paragraph would shift every task and source block.
            guard closeIdx < maxBlocks, closeIdx < runBudget else { throw Limit.structure }
            for row in 0...closeIdx {
                if row.isMultiple(of: 256) { try Task.checkCancellation() }
                blocks.append(.paragraph(runs: [.init(text: lines[row], code: true)]))
                runBudget -= 1
            }
            warn("YAML frontmatter was kept as literal text.")
            i = closeIdx + 1
        }

        while i < lines.count {
            try Task.checkCancellation()
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip blank separators between blocks.
            if trimmed.isEmpty {
                i += 1
                continue
            }

            guard blocks.count < maxBlocks else { throw Limit.structure }

            // Fenced code block (3+ backticks or tildes).
            if let fence = openingFence(in: line) {
                var codeLines: [String] = []
                i += 1
                var closed = false
                while i < lines.count {
                    try Task.checkCancellation()
                    if isClosingFence(lines[i], char: fence.char, minCount: fence.count) {
                        closed = true
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                if !closed {
                    // A final separator creates one empty component at EOF.
                    // Earlier blank lines and all whitespace in code are content.
                    if codeLines.last == "" { codeLines.removeLast() }
                    warn("An unclosed code fence was preserved to the end of the file.")
                }
                blocks.append(.codeBlock(
                    languageID: fence.info.isEmpty ? nil : fence.info,
                    source: codeLines.joined(separator: "\n"),
                    unclosed: !closed
                ))
                continue
            }

            // Display equation block ($$ ... $$).
            if trimmed.hasPrefix("$$") {
                let remainder = String(trimmed.dropFirst(2))
                if remainder.hasSuffix("$$") && remainder.count >= 2 && trimmed != "$$" {
                    let inner = String(remainder.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    blocks.append(.equationBlock(source: inner, unclosed: false))
                    i += 1
                    continue
                }
                var eqLines: [String] = []
                if !remainder.trimmingCharacters(in: .whitespaces).isEmpty {
                    eqLines.append(remainder)
                }
                i += 1
                var closed = false
                while i < lines.count {
                    try Task.checkCancellation()
                    let eqTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    if eqTrim.hasSuffix("$$") {
                        let before = String(eqTrim.dropLast(2))
                        if !before.trimmingCharacters(in: .whitespaces).isEmpty { eqLines.append(before) }
                        closed = true
                        i += 1
                        break
                    }
                    eqLines.append(lines[i])
                    i += 1
                }
                if !closed {
                    warn("An unclosed equation block ($$) was preserved to the end of the file.")
                }
                blocks.append(.equationBlock(source: eqLines.joined(separator: "\n"), unclosed: !closed))
                continue
            }

            // Exact standalone marker emitted by Veritas. Code and math
            // consume their own bodies before reaching this branch.
            if line == "<!-- pagebreak -->" {
                blocks.append(.pageBreak)
                i += 1
                continue
            }

            // Horizontal rule / divider.
            if isDivider(trimmed) {
                blocks.append(.divider)
                i += 1
                continue
            }

            // ATX heading (# .. ######).
            if let heading = parseHeading(trimmed) {
                let runs = try parseInline(heading.text, budget: &runBudget, warn: warn)
                let plainHeading = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if heading.level == 1 && !plainHeading.isEmpty && (title == nil || title == fallbackTitle) {
                    title = plainHeading
                }
                blocks.append(.heading(level: heading.level, runs: runs))
                i += 1
                continue
            }

            // GFM pipe table (header row + separator row).
            if i + 1 < lines.count, line.contains("|"), try isTableSeparator(lines[i + 1]) {
                let headers = try splitTableRow(line)
                try reserveRow(headers.count)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrim = rowLine.trimmingCharacters(in: .whitespaces)
                    guard !rowTrim.isEmpty, rowLine.contains("|") else { break }
                    try Task.checkCancellation()
                    try reserveRow(headers.count)
                    var cells = try splitTableRow(rowLine)
                    if cells.count < headers.count {
                        cells.append(contentsOf: Array(repeating: "", count: headers.count - cells.count))
                    } else if cells.count > headers.count {
                        let last = headers.count - 1
                        cells = Array(cells.prefix(last)) + [cells.dropFirst(last).joined(separator: " | ")]
                        warn("Extra table values were kept together in the last column.")
                    }
                    rows.append(cells)
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote.
            if trimmed.hasPrefix(">") {
                let content = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                blocks.append(.blockquote(runs: try parseInline(content, budget: &runBudget, warn: warn)))
                i += 1
                continue
            }

            // Unordered / ordered / task list item.
            if let item = parseListItem(line) {
                blocks.append(.listItem(
                    ordered: item.ordered,
                    depth: item.depth,
                    isTask: item.isTask,
                    runs: try parseInline(item.text, budget: &runBudget, warn: warn)
                ))
                i += 1
                continue
            }

            // Raw HTML kept verbatim with concise warning.
            if looksLikeRawHTML(trimmed) {
                blocks.append(.paragraph(runs: [.init(text: line)]))
                warn("Raw HTML syntax was kept as literal text.")
                i += 1
                continue
            }

            // Paragraph line.
            blocks.append(.paragraph(runs: try parseInline(line, budget: &runBudget, warn: warn)))
            i += 1
        }

        return ParsedMarkdownDocument(title: title, blocks: blocks, warnings: warnings)
    }

    // MARK: - Block helpers

    private static func openingFence(in line: String) -> (char: Character, count: Int, info: String)? {
        let stripped = line.drop(while: { $0 == " " })
        guard let first = stripped.first, first == "`" || first == "~" else { return nil }
        let count = stripped.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let info = String(stripped.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        if first == "`" && info.contains("`") { return nil }
        return (first, count, info)
    }

    private static func isClosingFence(_ line: String, char: Character, minCount: Int) -> Bool {
        let stripped = line.drop(while: { $0 == " " })
        let count = stripped.prefix(while: { $0 == char }).count
        guard count >= minCount else { return false }
        return stripped.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        let count = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(count) else { return nil }
        let rest = trimmed.dropFirst(count)
        guard rest.first == " " || rest.first == "\t" || rest.isEmpty else { return nil }
        var text = String(rest).trimmingCharacters(in: .whitespaces)
        if text.hasSuffix("#") {
            let withoutTrailing = text.reversed().drop(while: { $0 == "#" })
            if withoutTrailing.first == " " || withoutTrailing.first == "\t" {
                text = String(withoutTrailing.reversed()).trimmingCharacters(in: .whitespaces)
            }
        }
        return (count, text)
    }

    private static func isTableSeparator(_ line: String) throws -> Bool {
        guard line.contains("-"), line.contains("|") else { return false }
        let cells = try splitTableRow(line)
        guard !cells.isEmpty, line.contains("|") else { return false }
        return cells.allSatisfy { cell in
            let t = cell.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return false }
            let core = t.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 3 && core.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableRow(_ line: String) throws -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for (offset, ch) in trimmed.enumerated() {
            if offset.isMultiple(of: 1024) { try Task.checkCancellation() }
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                guard cells.count < maxGridCells - 1 else { throw Limit.grid }
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseListItem(_ line: String) -> (ordered: Bool, depth: Int, isTask: Bool?, text: String)? {
        var indentSpaces = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == " " { indentSpaces += 1; idx = line.index(after: idx) }
            else if ch == "\t" { indentSpaces += 2; idx = line.index(after: idx) }
            else { break }
        }
        let rest = line[idx...]
        let depth = min(8, indentSpaces / 2)

        if let marker = rest.first, marker == "-" || marker == "*" || marker == "+" {
            let afterMarker = rest.dropFirst()
            guard afterMarker.first == " " || afterMarker.first == "\t" else { return nil }
            let body = String(afterMarker).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("[ ] ") || body == "[ ]" {
                let text = body == "[ ]" ? "" : String(body.dropFirst(4))
                return (false, depth, false, text)
            }
            if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") || body == "[x]" || body == "[X]" {
                let text = body.count == 3 ? "" : String(body.dropFirst(4))
                return (false, depth, true, text)
            }
            return (false, depth, nil, body)
        }

        let digits = rest.prefix(while: { $0.isNumber })
        if !digits.isEmpty {
            let afterDigits = rest.dropFirst(digits.count)
            if let punct = afterDigits.first, punct == "." || punct == ")" {
                let afterPunct = afterDigits.dropFirst()
                if afterPunct.first == " " || afterPunct.first == "\t" {
                    return (true, depth, nil, String(afterPunct).trimmingCharacters(in: .whitespaces))
                }
            }
        }
        return nil
    }

    private static func looksLikeRawHTML(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("<"), trimmed.contains(">"), !trimmed.hasPrefix("<http") else { return false }
        let after = trimmed.dropFirst()
        guard let first = after.first else { return false }
        return first == "/" || first == "!" || first.isLetter
    }

    // MARK: - Inline parser

    private static func safeWebURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url.absoluteString
    }

    private static func parseInline(_ input: String, budget: inout Int, warn: (String) -> Void) throws -> [ParsedMarkdownDocument.InlineRun] {
        var runs: [ParsedMarkdownDocument.InlineRun] = []
        var buffer = ""
        func flush() {
            if !buffer.isEmpty {
                runs.append(.init(text: buffer))
                buffer = ""
            }
        }

        guard budget > 0 else { throw Limit.structure }
        if !input.utf8.contains(where: { [42, 91, 92, 96, 126].contains($0) }) {
            budget -= 1
            return [.init(text: input)]
        }
        var chars = [Character]()
        for (offset, ch) in input.enumerated() {
            if offset.isMultiple(of: 1024) { try Task.checkCancellation() }
            chars.append(ch)
        }
        // Each delimiter's queries advance monotonically. Cache the next unescaped
        // match, including exhaustion, so unmatched openers never rescan a suffix.
        var lastTick = [Int: Int]()
        func tickEnd(_ start: Int) throws -> Int {
            var end = start
            while end < chars.count, chars[end] == "\u{60}" {
                if end.isMultiple(of: 1024) { try Task.checkCancellation() }
                end += 1
            }
            return end
        }
        // Only look ahead when a matching delimiter is known to exist.
        // Successful searches consume their entire range. Storage scales
        // with the number of distinct widths, not the number of ticks.
        if input.utf8.contains(96) {
            var offset = 0
            while offset < chars.count {
                if offset.isMultiple(of: 1024) { try Task.checkCancellation() }
                guard chars[offset] == "\u{60}" else { offset += 1; continue }
                let end = try tickEnd(offset)
                lastTick[end - offset] = offset
                offset = end
            }
        }
        var singles = [Character: Int]()
        var pairs = [Character: Int]()
        func closing(_ target: Character, from start: Int, pair: Bool = false) throws -> Int? {
            if let next = pair ? pairs[target] : singles[target], next >= start {
                return next < chars.count ? next : nil
            }
            var cursor = start
            while cursor < chars.count {
                if cursor % 1024 < 2 { try Task.checkCancellation() }
                if chars[cursor] == "\\" { cursor += 2; continue }
                if chars[cursor] == target, !pair || (cursor + 1 < chars.count && chars[cursor + 1] == target) {
                    break
                }
                cursor += 1
            }
            if pair { pairs[target] = cursor } else { singles[target] = cursor }
            return cursor < chars.count ? cursor : nil
        }
        var i = 0
        var iterations = 0
        while i < chars.count {
            if iterations.isMultiple(of: 1024) { try Task.checkCancellation() }
            iterations += 1
            guard runs.count <= budget else { throw Limit.structure }
            let ch = chars[i]

            // Backslash escape for ASCII punctuation.
            if ch == "\\", i + 1 < chars.count {
                buffer.append(chars[i + 1])
                i += 2
                continue
            }

            // Image syntax `![alt](target)` — never reads local disk or fetches remote URLs.
            if ch == "!", i + 1 < chars.count, chars[i + 1] == "[",
               let closeBracket = try closing("]", from: i + 2),
               closeBracket + 1 < chars.count, chars[closeBracket + 1] == "(",
               let closeParen = try closing(")", from: closeBracket + 2) {
                flush()
                let alt = String(chars[(i + 2)..<closeBracket])
                let target = String(chars[(closeBracket + 2)..<closeParen]).trimmingCharacters(in: .whitespaces)
                let label = alt.isEmpty ? target : alt
                runs.append(.init(text: "[Image: \(label)]"))
                warn("Referenced image '\(target)' was not loaded (offline import).")
                i = closeParen + 1
                continue
            }

            // Link syntax `[label](target)`.
            if ch == "[",
               let closeBracket = try closing("]", from: i + 1),
               closeBracket + 1 < chars.count, chars[closeBracket + 1] == "(",
               let closeParen = try closing(")", from: closeBracket + 2) {
                flush()
                let label = String(chars[(i + 1)..<closeBracket])
                let target = String(chars[(closeBracket + 2)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if let safe = safeWebURL(target) {
                    runs.append(.init(text: label.isEmpty ? safe : label, linkURL: safe))
                } else {
                    runs.append(.init(text: "\(label) (\(target))"))
                    warn("Relative or unsupported link '\(target)' was kept as literal text.")
                }
                i = closeParen + 1
                continue
            }

            // Only equal-width backtick runs close a code span. Within code, a
            // backslash is source, not an escape for the closing delimiter.
            if ch == "\u{60}" {
                let start = try tickEnd(i)
                let width = start - i
                if let last = lastTick[width], last >= start {
                    var close = start
                    while close <= last {
                        if close.isMultiple(of: 1024) { try Task.checkCancellation() }
                        guard chars[close] == "\u{60}" else { close += 1; continue }
                        let after = try tickEnd(close)
                        if after - close == width { break }
                        close = after
                    }
                    if close <= last {
                        flush()
                        var body = chars[start..<close]
                        if body.first == " ", body.last == " ", body.contains(where: { $0 != " " }) {
                            body = body.dropFirst().dropLast()
                        }
                        runs.append(.init(text: String(body), code: true))
                        i = close + width
                        continue
                    }
                }
                buffer.append(contentsOf: chars[i..<start])
                i = start
                continue
            }

            // Strong emphasis `**bold**`.
            if ch == "*", i + 1 < chars.count, chars[i + 1] == "*",
               let close = try closing("*", from: i + 2, pair: true) {
                flush()
                runs.append(.init(text: String(chars[(i + 2)..<close]), bold: true))
                i = close + 2
                continue
            }

            // Strikethrough `~~strike~~`.
            if ch == "~", i + 1 < chars.count, chars[i + 1] == "~",
               let close = try closing("~", from: i + 2, pair: true) {
                flush()
                runs.append(.init(text: String(chars[(i + 2)..<close]), strikethrough: true))
                i = close + 2
                continue
            }

            // Emphasis `*italic*`.
            if ch == "*", let close = try closing("*", from: i + 1), close > i + 1 {
                flush()
                runs.append(.init(text: String(chars[(i + 1)..<close]), italic: true))
                i = close + 1
                continue
            }

            buffer.append(ch)
            i += 1
        }
        flush()
        budget -= max(1, runs.count)
        guard budget >= 0 else { throw Limit.structure }
        try Task.checkCancellation()
        return runs.isEmpty ? [.init(text: "")] : runs
    }
}
