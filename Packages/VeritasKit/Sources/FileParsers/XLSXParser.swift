import Foundation

/// SpreadsheetML (`.xlsx`) reader. Keeps formula metadata alongside the grid, which
/// the App layer renders as a native Veritas table.
public enum XLSXParser {

    private static let maxRows = 4_000
    private static let maxColumns = 128

    public static func parse(_ data: Data) throws -> ParsedWorkbook {
        let archive: ZipArchiveReader
        do {
            archive = try ZipArchiveReader(data: data)
        } catch {
            throw FileParseError.corruptFile("XLSX container")
        }
        return try parse(archive: archive)
    }

    public static func parse(archive: ZipArchiveReader) throws -> ParsedWorkbook {
        let sharedStrings = loadSharedStrings(archive: archive)

        guard let workbookData = archive.dataIfPresent("xl/workbook.xml"),
              let workbook = try? OOXMLSupport.parsePart(workbookData) else {
            throw FileParseError.missingContent("xl/workbook.xml")
        }

        let relationships = loadRelationships(archive: archive, part: "xl/_rels/workbook.xml.rels")

        var sheets: [ParsedSheet] = []
        for (offset, sheet) in workbook.descendants(named: "sheet").enumerated() {
            let name = sheet.attribute("name") ?? "Sheet \(sheets.count + 1)"
            let relationshipID = sheet.namespacedAttribute("id")
            let target: String?
            if let relationshipID, let resolved = relationships[relationshipID] {
                target = resolve(target: resolved)
            } else {
                // Fall back to the conventional part for this sheet index.
                target = "xl/worksheets/sheet\(offset + 1).xml"
            }

            guard let target,
                  let sheetData = archive.dataIfPresent(target),
                  let sheetRoot = try? OOXMLSupport.parsePart(sheetData) else { continue }

            sheets.append(try parseSheet(sheetRoot, name: name, sharedStrings: sharedStrings))
        }

        if sheets.isEmpty {
            // Some writers name parts differently; sweep any worksheet parts.
            for candidate in archive.entryNames(withSuffix: ".xml").filter({ $0.contains("worksheets/sheet") }).sorted() {
                guard let data = archive.dataIfPresent(candidate),
                      let root = try? OOXMLSupport.parsePart(data) else { continue }
                let sheet = try parseSheet(root, name: "Sheet \(sheets.count + 1)", sharedStrings: sharedStrings)
                if !sheet.rows.isEmpty { sheets.append(sheet) }
            }
        }

        sheets = sheets.filter { !$0.rows.isEmpty }
        guard !sheets.isEmpty else {
            throw FileParseError.missingContent("worksheet cells")
        }
        return ParsedWorkbook(sheets: sheets)
    }

    // MARK: - Rows

    private static func parseSheet(_ root: XMLNode, name: String, sharedStrings: [String]) throws -> ParsedSheet {
        var sheet = ParsedSheet(name: name, rows: [])
        guard let data = root.firstDescendant(named: "sheetData") else { return sheet }
        var nextRow = 0
        var width = 0
        for node in data.children(named: "row") {
            let cells = node.children(named: "c")
            let firstReference = cells.first?.attribute("r")
            let number = node.attribute("r").flatMap(Int.init)
                ?? firstReference.flatMap { Int($0.drop(while: { $0.isLetter })) }
                ?? (nextRow + 1)
            guard number > 0 else { throw FileParseError.corruptFile("Invalid worksheet row") }
            nextRow = min(maxRows, number)
            let row = number - 1
            var nextColumn = 0
            for cell in cells {
                let col = cell.attribute("r").flatMap(columnIndex(fromReference:)) ?? nextColumn
                nextColumn = col + 1
                let formula = cell.firstChild(named: "f")
                let value = cellValue(cell, sharedStrings: sharedStrings)
                // Ignore formatting-only cells, but keep formulas even without a cached result.
                guard formula != nil || !value.isEmpty else { continue }
                guard row < maxRows, col < maxColumns else {
                    throw FileParseError.fileTooLarge("XLSX worksheet exceeds \(maxRows) rows or \(maxColumns) columns")
                }
                while sheet.rows.count <= row { sheet.rows.append([]) }
                while sheet.rows[row].count <= col { sheet.rows[row].append("") }
                width = max(width, col + 1)
                if let formula {
                    let expression = formula.allText
                    let cache = cell.firstChild(named: "v").map { _ in value }
                    sheet.formulas[row, default: [:]][col] = ParsedCellFormula(
                        expression: expression, cachedValue: cache, kind: formula.attribute("t") ?? "normal",
                        sharedIndex: formula.attribute("si"))
                    sheet.rows[row][col] = value.isEmpty ? "=" + expression : value
                } else {
                    sheet.formulas[row]?[col] = nil
                    sheet.rows[row][col] = value
                }
            }
        }
        for i in sheet.rows.indices {
            let missing = width - sheet.rows[i].count
            if missing > 0 { sheet.rows[i].append(contentsOf: repeatElement("", count: missing)) }
        }
        return sheet
    }

    private static func cellValue(_ cell: XMLNode, sharedStrings: [String]) -> String {
        let type = cell.attribute("t") ?? "n"

        if type == "inlineStr" {
            if let inline = cell.firstChild(named: "is") {
                return inline.allText
            }
            return ""
        }

        let raw = cell.firstChild(named: "v")?.allText ?? ""

        switch type {
        case "s":
            if let index = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)), sharedStrings.indices.contains(index) {
                return sharedStrings[index]
            }
            return ""
        case "b":
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "1", "true": return "TRUE"
            case "0", "false": return "FALSE"
            default: return raw
            }
        case "str", "e": return raw
        default:
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func columnIndex(fromReference reference: String) -> Int? {
        var value = 0
        var found = false
        for scalar in reference.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { break }
            if value > maxColumns { return maxColumns }
            value = value * 26 + Int(scalar.value - 64)
            found = true
        }
        return found ? value - 1 : nil
    }

    // MARK: - Supporting parts

    private static func loadSharedStrings(archive: ZipArchiveReader) -> [String] {
        guard let data = archive.dataIfPresent("xl/sharedStrings.xml"),
              let root = try? OOXMLSupport.parsePart(data) else { return [] }
        return root.children(named: "si").map { entry in
            if let single = entry.firstChild(named: "t") { return single.allText }
            var joined = ""
            for run in entry.children(named: "r") {
                joined += run.firstChild(named: "t")?.allText ?? ""
            }
            if joined.isEmpty {
                joined = entry.descendants(named: "t").map(\.allText).joined()
            }
            return joined
        }
    }

    private static func loadRelationships(archive: ZipArchiveReader, part: String) -> [String: String] {
        guard let data = archive.dataIfPresent(part),
              let root = try? OOXMLSupport.parsePart(data) else { return [:] }
        var result: [String: String] = [:]
        for relationship in root.children(named: "Relationship") {
            guard let id = relationship.attribute("Id"),
                  let target = relationship.attribute("Target") else { continue }
            result[id] = target
        }
        return result
    }

    /// Worksheet targets are relative to `xl/`.
    private static func resolve(target: String) -> String {
        var components = target.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        var stack = ["xl"]
        if target.hasPrefix("/") {
            stack = []
            components = components.filter { $0 != "." }
        }
        for component in components {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(component)
        }
        return stack.joined(separator: "/")
    }
}
