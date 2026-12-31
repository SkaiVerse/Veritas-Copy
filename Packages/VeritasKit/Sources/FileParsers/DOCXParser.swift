import Foundation

/// WordprocessingML (`.docx`) reader. Word 2007+ files are ZIP containers of
/// XML parts, so a text-preserving extraction (headings, bold/italic/underline,
/// lists, tables, embedded pictures) needs only Foundation.
public enum DOCXParser {

    public static func parse(_ data: Data) throws -> ParsedTextDocument {
        let archive: ZipArchiveReader
        do {
            archive = try ZipArchiveReader(data: data)
        } catch {
            throw FileParseError.corruptFile("DOCX container")
        }
        return try parse(archive: archive)
    }

    public static func parse(archive: ZipArchiveReader) throws -> ParsedTextDocument {
        let documentPart = try OOXMLSupport.primaryPart(
            in: archive,
            contentTypeSuffixes: ["wordprocessingml.document.main+xml"]
        ) ?? "word/document.xml"

        guard let documentData = archive.dataIfPresent(documentPart) else {
            throw FileParseError.missingContent("word/document.xml")
        }
        let body: XMLNode
        do {
            let root = try OOXMLSupport.parsePart(documentData)
            guard let bodyNode = root.firstChild(named: "body") ?? root.firstDescendant(named: "body") else {
                throw FileParseError.corruptFile("DOCX body")
            }
            body = bodyNode
        } catch let error as FileParseError {
            throw error
        } catch {
            throw FileParseError.corruptFile("DOCX document part")
        }

        let baseDirectory = (documentPart as NSString).deletingLastPathComponent // "word"
        let filename = (documentPart as NSString).lastPathComponent
        let prefix = baseDirectory.isEmpty ? "" : baseDirectory + "/"
        let relationships = loadRelationships(archive: archive, part: "\(prefix)_rels/\(filename).rels")
        let headingStyles = loadHeadingStyles(archive: archive, baseDirectory: baseDirectory)

        var blocks: [ParsedBlock] = []
        var images: [ParsedImage] = []
        var imageIDs = Set<String>()

        var document = ParsedTextDocument()
        if let coreTitle = loadCoreTitle(archive: archive) { document.title = coreTitle }

        func appendImage(reference: String) {
            guard let target = relationships[reference] else { return }
            guard !imageIDs.contains(reference) else { return }
            let path = normalize(target: target, relativeTo: baseDirectory)
            guard let payload = archive.dataIfPresent(path), payload.count > 32 else { return }
            imageIDs.insert(reference)
            let ext = (path as NSString).pathExtension.lowercased()
            images.append(ParsedImage(
                id: reference,
                data: payload,
                fileExtension: ext.isEmpty ? ImageFormatSniffer.fileExtension(for: payload) : ext
            ))
        }

        walk(children: body.children,
             headingStyles: headingStyles,
             blocks: &blocks,
             appendImage: appendImage)

        for block in blocks {
            if case let .image(id) = block { appendImage(reference: id) }
        }

        if blocks.isEmpty {
            throw FileParseError.missingContent("DOCX text")
        }
        document.blocks = blocks
        document.images = images
        return document
    }

    // MARK: - Walking

    private static func walk(children: [XMLNode],
                             headingStyles: [String: Int],
                             blocks: inout [ParsedBlock],
                             appendImage: (String) -> Void) {
        for child in children {
            switch child.name {
            case "p":
                appendParagraph(child, headingStyles: headingStyles, blocks: &blocks)
            case "tbl":
                appendTable(child, headingStyles: headingStyles, blocks: &blocks)
            case "sdt", "sdtContent", "body", "tc":
                walk(children: child.children, headingStyles: headingStyles, blocks: &blocks, appendImage: appendImage)
            default:
                if !child.children.isEmpty {
                    walk(children: child.children, headingStyles: headingStyles, blocks: &blocks, appendImage: appendImage)
                }
            }
        }
    }

    private static func appendParagraph(_ paragraph: XMLNode,
                                        headingStyles: [String: Int],
                                        blocks: inout [ParsedBlock]) {
        var runs: [ParsedRun] = []
        var pendingImageIDs: [String] = []
        collectRuns(from: paragraph, bold: false, italic: false, underline: false,
                    runs: &runs, imageIDs: &pendingImageIDs)

        // Word uses a space-preserving run for whitespace; strip pure-whitespace
        // paragraphs (they're often numbering placeholders).
        let visible = runs.filter { !$0.text.isEmpty }
        let text = visible.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)

        if !text.isEmpty {
            if let styleId = paragraph.firstChild(named: "pPr")?.firstChild(named: "pStyle")?.attribute("val"),
               let level = headingLevel(styleId: styleId, headingStyles: headingStyles) {
                blocks.append(.heading(level: level, runs: visible))
            } else if let numbering = paragraph.firstChild(named: "pPr")?.firstChild(named: "numPr") {
                let depth = numbering.firstChild(named: "ilvl")?.attribute("val").flatMap { Int($0) } ?? 0
                blocks.append(.listItem(ordered: false, depth: max(0, min(depth, 5)), runs: visible))
            } else {
                blocks.append(.paragraph(visible))
            }
        }

        for id in pendingImageIDs {
            blocks.append(.image(imageID: id))
        }
    }

    private static func appendTable(_ table: XMLNode,
                                    headingStyles: [String: Int],
                                    blocks: inout [ParsedBlock]) {
        for row in table.children(named: "tr") {
            var cells: [String] = []
            for cell in row.children(named: "tc") {
                var cellRuns: [ParsedRun] = []
                var ignored: [String] = []
                for paragraph in cell.children(named: "p") {
                    if !cellRuns.isEmpty { cellRuns.append(ParsedRun(text: "\n")) }
                    collectRuns(from: paragraph, bold: false, italic: false, underline: false,
                                runs: &cellRuns, imageIDs: &ignored)
                }
                let text = cellRuns.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                cells.append(text)
            }
            let joined = cells.joined(separator: "\t")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(.paragraph([ParsedRun(text: joined)]))
            }
        }
    }

    private static func collectRuns(from node: XMLNode,
                                    bold: Bool,
                                    italic: Bool,
                                    underline: Bool,
                                    runs: inout [ParsedRun],
                                    imageIDs: inout [String]) {
        for child in node.children {
            switch child.name {
            case "r":
                appendRun(child, bold: bold, italic: italic, underline: underline,
                          runs: &runs, imageIDs: &imageIDs)
            case "hyperlink", "smartTag", "ins", "del", "sdt", "sdtContent", "fldSimple":
                collectRuns(from: child, bold: bold, italic: italic, underline: underline,
                            runs: &runs, imageIDs: &imageIDs)
            case "drawing", "pict", "object":
                if let embed = firstEmbedReference(in: child) { imageIDs.append(embed) }
            default:
                if !child.children.isEmpty {
                    collectRuns(from: child, bold: bold, italic: italic, underline: underline,
                                runs: &runs, imageIDs: &imageIDs)
                }
            }
        }
    }

    private static func appendRun(_ run: XMLNode,
                                  bold: Bool,
                                  italic: Bool,
                                  underline: Bool,
                                  runs: inout [ParsedRun],
                                  imageIDs: inout [String]) {
        var isBold = bold
        var isItalic = italic
        var isUnderline = underline
        if let properties = run.firstChild(named: "rPr") {
            if let b = properties.firstChild(named: "b"), !isFalse(b.attribute("val")) { isBold = true }
            if let i = properties.firstChild(named: "i"), !isFalse(i.attribute("val")) { isItalic = true }
            if let u = properties.firstChild(named: "u"), !isFalse(u.attribute("val")), u.attribute("val") != "none" {
                isUnderline = true
            }
        }

        for child in run.children {
            switch child.name {
            case "t":
                let text = child.allText
                if !text.isEmpty {
                    runs.append(ParsedRun(text: text, bold: isBold, italic: isItalic, underline: isUnderline))
                }
            case "tab":
                runs.append(ParsedRun(text: "\t", bold: isBold, italic: isItalic, underline: isUnderline))
            case "br", "cr":
                runs.append(ParsedRun(text: "\n", bold: isBold, italic: isItalic, underline: isUnderline))
            case "noBreakHyphen":
                runs.append(ParsedRun(text: "-", bold: isBold, italic: isItalic, underline: isUnderline))
            case "drawing", "pict", "object":
                if let embed = firstEmbedReference(in: child) { imageIDs.append(embed) }
            case "rPr", "fldChar", "instrText", "footnoteReference", "endnoteReference":
                continue
            default:
                if !child.children.isEmpty {
                    collectRuns(from: child, bold: isBold, italic: isItalic, underline: isUnderline,
                                runs: &runs, imageIDs: &imageIDs)
                }
            }
        }
    }

    private static func firstEmbedReference(in node: XMLNode) -> String? {
        if let blip = node.firstDescendant(named: "blip") {
            return blip.attribute("embed") ?? blip.attribute("link")
        }
        if let fill = node.firstDescendant(named: "fill") {
            return fill.namespacedAttribute("embed") ?? fill.attribute("embed")
        }
        if let imageData = node.firstDescendant(named: "imagedata") {
            return imageData.namespacedAttribute("id") ?? imageData.attribute("id")
        }
        return nil
    }

    private static func isFalse(_ value: String?) -> Bool {
        guard let value else { return false }
        return value == "0" || value.lowercased() == "false" || value.lowercased() == "off"
    }

    // MARK: - Supporting parts

    private static func headingLevel(styleId: String, headingStyles: [String: Int]) -> Int? {
        if let level = headingStyles[styleId] { return level }
        let lower = styleId.lowercased()
        if lower == "title" { return 1 }
        if lower == "subtitle" { return 2 }
        if lower.hasPrefix("heading"), let digit = lower.last, let level = digit.wholeNumberValue {
            return min(max(level, 1), 9)
        }
        return nil
    }

    /// Reads `word/styles.xml` and returns `styleId → heading level` for styles
    /// whose name is a localized "heading N"/"Title".
    private static func loadHeadingStyles(archive: ZipArchiveReader, baseDirectory: String) -> [String: Int] {
        let path = baseDirectory.isEmpty ? "styles.xml" : "\(baseDirectory)/styles.xml"
        guard let data = archive.dataIfPresent(path),
              let root = try? OOXMLSupport.parsePart(data) else { return [:] }

        var result: [String: Int] = [:]
        for style in root.descendants(named: "style") {
            guard let styleId = style.attribute("styleId") else { continue }
            let name = style.firstChild(named: "name")?.attribute("val")?.lowercased() ?? styleId.lowercased()
            if name.contains("heading") || name.contains("berschrift") || name.contains("titre") || name.contains("título") {
                if let digit = name.last, let level = digit.wholeNumberValue {
                    result[styleId] = min(max(level, 1), 9)
                } else {
                    result[styleId] = 1
                }
            } else if name == "title" {
                result[styleId] = 1
            }
        }
        return result
    }

    private static func loadRelationships(archive: ZipArchiveReader, part: String) -> [String: String] {
        guard let data = archive.dataIfPresent(part),
              let root = try? OOXMLSupport.parsePart(data) else { return [:] }
        var result: [String: String] = [:]
        for relationship in root.children(named: "Relationship") {
            guard let id = relationship.attribute("Id"),
                  let target = relationship.attribute("Target") else { continue }
            let mode = relationship.attribute("TargetMode") ?? "Internal"
            guard mode == "Internal" else { continue }
            result[id] = target
        }
        return result
    }

    private static func loadCoreTitle(archive: ZipArchiveReader) -> String? {
        guard let data = archive.dataIfPresent("docProps/core.xml"),
              let root = try? OOXMLSupport.parsePart(data) else { return nil }
        let title = root.firstDescendant(named: "title")?.allText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty ?? true) ? nil : title
    }

    private static func normalize(target: String, relativeTo baseDirectory: String) -> String {
        var components = target.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        if target.hasPrefix("/") {
            components = components.filter { $0 != "." }
            return components.joined(separator: "/")
        }
        var stack = baseDirectory.split(separator: "/").map(String.init).filter { !$0.isEmpty }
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
