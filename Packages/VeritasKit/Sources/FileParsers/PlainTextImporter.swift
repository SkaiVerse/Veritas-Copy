import Foundation

/// Imports plain text (`.txt`) and comma-separated values (`.csv`). Kept free
/// of UIKit so it runs identically in the macOS test suite.
public enum PlainTextImporter {

    /// Upper bound for a text import; larger files are almost always logs or
    /// data dumps that would stall the editor.
    public static let maxTextBytes = 30 * 1024 * 1024

    public static func decodeText(_ data: Data) throws -> String {
        guard !data.isEmpty else {
            throw FileParseError.corruptFile("empty text file")
        }
        guard data.count <= maxTextBytes else {
            throw FileParseError.fileTooLarge("\(data.count / (1024 * 1024)) MB text")
        }

        let bytes = [UInt8](data.prefix(4))
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            if let text = String(data: data.dropFirst(3), encoding: .utf8) { return text }
        }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            if let text = String(data: data, encoding: .utf16LittleEndian) { return text }
        }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            if let text = String(data: data, encoding: .utf16BigEndian) { return text }
        }

        // BOM-less UTF-16 must be probed before UTF-8: a NUL byte is valid UTF-8
        // (U+0000), so a UTF-16 document would otherwise decode as text with
        // interleaved NULs instead of the intended characters.
        if let text = tryUTF16WithoutBOM(data) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        for encoding in [String.Encoding.windowsCP1252, .isoLatin1, .macOSRoman] {
            if let text = String(data: data, encoding: encoding) { return text }
        }
        throw FileParseError.encodingFailure
    }

    /// Detects BOM-less UTF-16 by looking for NUL bytes on one byte parity.
    private static func tryUTF16WithoutBOM(_ data: Data) -> String? {
        guard data.count >= 4, data.count % 2 == 0 else { return nil }
        let sample = [UInt8](data.prefix(min(data.count, 4096)))
        var evenNuls = 0
        var oddNuls = 0
        for (index, byte) in sample.enumerated() where byte == 0 {
            if index % 2 == 0 { evenNuls += 1 } else { oddNuls += 1 }
        }
        guard (evenNuls + oddNuls) >= sample.count / 4 else { return nil }
        let encoding: String.Encoding = oddNuls >= evenNuls ? .utf16LittleEndian : .utf16BigEndian
        return String(data: data, encoding: encoding)
    }

    public static func textDocument(from data: Data, fallbackTitle: String?) throws -> ParsedTextDocument {
        let text = try decodeText(data)
        return ParsedTextDocument(
            title: fallbackTitle,
            author: nil,
            blocks: blocks(fromPlainText: text),
            images: []
        )
    }

    /// Splits text into paragraphs on blank lines; single newlines are kept
    /// inside the paragraph so soft wraps survive the round trip.
    public static func blocks(fromPlainText text: String) -> [ParsedBlock] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var blocks: [ParsedBlock] = []
        let paragraphs = normalized.components(separatedBy: "\n\n")
        for raw in paragraphs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            blocks.append(.paragraph([ParsedRun(text: trimmed)]))
        }
        if blocks.isEmpty {
            let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { blocks.append(.paragraph([ParsedRun(text: trimmed)])) }
        }
        return blocks
    }

    // MARK: - CSV

    public static func workbook(fromCSV data: Data, sheetName: String) throws -> ParsedWorkbook {
        let text = try decodeText(data)
        let rows = parseCSVRows(text)
        return ParsedWorkbook(sheets: [ParsedSheet(name: sheetName, rows: rows)])
    }

    /// RFC 4180-style parser: quoted fields may contain commas, newlines, and
    /// doubled quotes. Trailing empty line is dropped.
    public static func parseCSVRows(_ text: String) -> [[String]] {
        let delimiter: Character = {
            // Prefer the standard comma; fall back to semicolon/tab when the
            // file clearly uses them (common for European exports and TSV).
            let header = text.prefix(4096)
            var commas = 0, semicolons = 0, tabs = 0
            for ch in header {
                if ch == "," { commas += 1 }
                else if ch == ";" { semicolons += 1 }
                else if ch == "\t" { tabs += 1 }
            }
            if tabs > commas && tabs > semicolons { return "\t" }
            if semicolons > commas { return ";" }
            return ","
        }()

        var rows: [[String]] = []
        var currentRow: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character?

        func finishField() {
            currentRow.append(field)
            field = ""
        }
        func finishRow() {
            finishField()
            rows.append(currentRow)
            currentRow = []
        }

        while true {
            let ch: Character?
            if let pendingChar = pending {
                ch = pendingChar
                pending = nil
            } else {
                ch = iterator.next()
            }
            guard let ch else { break }

            if inQuotes {
                if ch == "\"" {
                    // Look ahead for an escaped quote.
                    if let next = iterator.next() {
                        if next == "\"" {
                            field.append("\"")
                        } else {
                            inQuotes = false
                            pending = next
                        }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
                continue
            }

            switch ch {
            case "\"":
                if field.isEmpty { inQuotes = true } else { field.append(ch) }
            case delimiter:
                finishField()
            case "\n":
                finishRow()
            case "\r":
                // Swallow CR; a following LF terminates the row.
                if let next = iterator.next() {
                    if next == "\n" {
                        finishRow()
                    } else {
                        finishRow()
                        pending = next
                    }
                } else {
                    finishRow()
                }
            default:
                field.append(ch)
            }
        }

        if !field.isEmpty || !currentRow.isEmpty { finishRow() }

        while let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.removeLast()
        }
        return rows
    }
}
