import Foundation

/// SpreadsheetML (`.xlsx`) reader. Extracts a string grid per worksheet, which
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
        for sheet in workbook.descendants(named: "sheet") {
            let name = sheet.attribute("name") ?? "Sheet \(sheets.count + 1)"
            let relationshipID = sheet.namespacedAttribute("id")
            let target: String?
            if let relationshipID, let resolved = relationships[relationshipID] {
                target = resolve(target: resolved)
            } else {
                // Fall back to the conventional part for this sheet index.
                target = "xl/worksheets/sheet\(sheets.count + 1).xml"
            }

            guard let target,
                  let sheetData = archive.dataIfPresent(target),
                  let sheetRoot = try? OOXMLSupport.parsePart(sheetData) else { continue }

            let rows = parseRows(sheetRoot, sharedStrings: sharedStrings)
            sheets.append(ParsedSheet(name: name, rows: rows))
        }

        if sheets.isEmpty {
            // Some writers name parts differently; sweep any worksheet parts.
            for candidate in archive.entryNames(withSuffix: ".xml").filter({ $0.contains("worksheets/sheet") }).sorted() {
                guard let data = archive.dataIfPresent(candidate),
                      let root = try? OOXMLSupport.parsePart(data) else { continue }
                let rows = parseRows(root, sharedStrings: sharedStrings)
                if !rows.isEmpty {
                    sheets.append(ParsedSheet(name: "Sheet \(sheets.count + 1)", rows: rows))
                }
            }
        }

        sheets = sheets.filter { !$0.rows.isEmpty }
        guard !sheets.isEmpty else {
            throw FileParseError.missingContent("worksheet cells")
        }
        return ParsedWorkbook(sheets: sheets)
    }

    // MARK: - Rows

    private static func parseRows(_ sheetRoot: XMLNode, sharedStrings: [String]) -> [[String]] {
        guard let sheetData = sheetRoot.firstDescendant(named: "sheetData") else { return [] }

        var grid: [[String]] = []
        var maxColumnCount = 0

        for rowNode in sheetData.children(named: "row") {
            if grid.count >= maxRows { break }

            var row = [String]()
            for cell in rowNode.children(named: "c") {
                let columnIndex = cell.attribute("r").flatMap { Self.columnIndex(fromReference: $0) } ?? row.count
                guard columnIndex >= 0, columnIndex < maxColumns else { continue }

                let value = cellValue(cell, sharedStrings: sharedStrings)
                while row.count <= columnIndex { row.append("") }
                row[columnIndex] = value
            }

            while let last = row.last, last.isEmpty { row.removeLast() }
            maxColumnCount = max(maxColumnCount, row.count)
            grid.append(row)
        }

        // Normalise to a rectangular grid so the table renders consistently.
        let targetWidth = min(maxColumnCount, maxColumns)
        return grid.map { row in
            if row.count < targetWidth {
                return row + Array(repeating: "", count: targetWidth - row.count)
            }
            return Array(row.prefix(targetWidth))
        }
    }

    private static func cellValue(_ cell: XMLNode, sharedStrings: [String]) -> String {
        let type = cell.attribute("t") ?? "n"

        if type == "inlineStr" {
            if let inline = cell.firstChild(named: "is") {
                return inline.allText.trimmingCharacters(in: .whitespacesAndNewlines)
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
            return raw.trimmingCharacters(in: .whitespacesAndNewlines) == "1" ? "TRUE" : "FALSE"
        case "str", "e":
            if let formula = cell.firstChild(named: "f")?.allText, !formula.isEmpty, raw.isEmpty {
                return "=\(formula)"
            }
            return raw
        default:
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func columnIndex(fromReference reference: String) -> Int? {
        var value = 0
        var found = false
        for scalar in reference.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { break }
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
