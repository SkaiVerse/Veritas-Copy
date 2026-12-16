import Foundation

/// FictionBook 2 (`.fb2`) reader. FB2 is a single XML document, so this needs
/// nothing beyond Foundation.
public enum FB2Parser {

    public static func parse(_ data: Data) throws -> ParsedTextDocument {
        guard data.count <= OOXMLSupport.maxPartBytes else {
            throw FileParseError.fileTooLarge("FB2")
        }
        let root: XMLNode
        do {
            root = try XMLTreeBuilder().parse(data)
        } catch {
            throw FileParseError.corruptFile("FB2 XML")
        }
        guard root.name == "FictionBook" || root.firstDescendant(named: "FictionBook") != nil else {
            throw FileParseError.corruptFile("not a FictionBook")
        }

        var document = ParsedTextDocument()
        if let titleInfo = root.firstDescendant(named: "title-info") {
            document.title = nonEmpty(titleInfo.firstChild(named: "book-title")?.allText)
            document.author = authorName(from: titleInfo)
            if let coverpage = titleInfo.firstChild(named: "coverpage"),
               let coverImage = coverpage.firstChild(named: "image") {
                document.coverImageID = imageReference(coverImage)
            }
        }

        for body in root.children(named: "body") {
            collectBlocks(from: body, sectionDepth: 0, into: &document.blocks)
        }

        document.images = parseBinaries(in: root)
        if document.blocks.isEmpty {
            throw FileParseError.missingContent("FB2 body")
        }
        return document
    }

    // MARK: - Structure

    /// `sectionDepth` counts the enclosing `<section>` elements, so the title of
    /// the outermost section (a top-level chapter) becomes heading level 1.
    private static func collectBlocks(from node: XMLNode, sectionDepth: Int, into blocks: inout [ParsedBlock]) {
        for child in node.children {
            switch child.name {
            case "binary":
                continue
            case "section":
                // Only sections raise the heading depth; other containers
                // (poem, epigraph, …) keep their parent's level.
                collectBlocks(from: child, sectionDepth: sectionDepth + 1, into: &blocks)
            case "title":
                let text = child.children(named: "p")
                    .map { $0.allText.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if !text.isEmpty {
                    blocks.append(.heading(level: min(max(sectionDepth, 1), 6), runs: [ParsedRun(text: text)]))
                }
            case "subtitle":
                let text = child.allText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append(.heading(level: min(max(sectionDepth + 1, 2), 6), runs: [ParsedRun(text: text)]))
                }
            case "p", "v":
                let runs = inlineRuns(from: child)
                if !runs.isEmpty { blocks.append(.paragraph(runs)) }
            case "image":
                if let image = imageReference(child) { blocks.append(.image(imageID: image)) }
            case "empty-line":
                continue
            case "table":
                // Flatten table cells into paragraphs so tabular FB2 content is
                // still preserved as readable text.
                for row in child.children(named: "tr") {
                    let cells = row.children(named: "td")
                        .map { $0.allText.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !cells.isEmpty {
                        blocks.append(.paragraph([ParsedRun(text: cells.joined(separator: "\t"))]))
                    }
                }
            default:
                if child.children.isEmpty {
                    let text = child.allText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { blocks.append(.paragraph([ParsedRun(text: text)])) }
                } else {
                    collectBlocks(from: child, sectionDepth: sectionDepth, into: &blocks)
                }
            }
        }
    }

    private static func inlineRuns(from node: XMLNode) -> [ParsedRun] {
        var runs: [ParsedRun] = []
        appendRuns(from: node, bold: false, italic: false, underline: false, into: &runs)
        // Trim leading/trailing whitespace of the whole paragraph while keeping
        // interior spacing intact.
        return trimmedRuns(runs)
    }

    private static func appendRuns(from node: XMLNode,
                                   bold: Bool,
                                   italic: Bool,
                                   underline: Bool,
                                   into runs: inout [ParsedRun]) {
        // Interleaved content keeps inline styling in place among the words.
        for item in node.content {
            switch item {
            case let .text(value):
                if !value.isEmpty {
                    runs.append(ParsedRun(text: value, bold: bold, italic: italic, underline: underline))
                }
            case let .element(child):
                switch child.name {
                case "strong", "b":
                    appendRuns(from: child, bold: true, italic: italic, underline: underline, into: &runs)
                case "emphasis", "i":
                    appendRuns(from: child, bold: bold, italic: true, underline: underline, into: &runs)
                case "strikethrough":
                    appendRuns(from: child, bold: bold, italic: italic, underline: underline, into: &runs)
                case "u":
                    appendRuns(from: child, bold: bold, italic: italic, underline: true, into: &runs)
                default:
                    appendRuns(from: child, bold: bold, italic: italic, underline: underline, into: &runs)
                }
            }
        }
    }

    private static func trimmedRuns(_ runs: [ParsedRun]) -> [ParsedRun] {
        var result = runs
        while let first = result.first {
            let trimmed = first.text.drop(while: { $0 == " " || $0 == "\n" || $0 == "\t" })
            if trimmed.isEmpty {
                result.removeFirst()
                continue
            }
            var updated = first
            updated.text = String(trimmed)
            result[0] = updated
            break
        }
        while let last = result.last {
            let trimmed = last.text.reversed().drop(while: { $0 == " " || $0 == "\n" || $0 == "\t" })
            if trimmed.isEmpty {
                result.removeLast()
                continue
            }
            var updated = last
            updated.text = String(trimmed.reversed())
            result[result.count - 1] = updated
            break
        }
        return result.filter { !$0.text.isEmpty }
    }

    private static func authorName(from titleInfo: XMLNode) -> String? {
        guard let author = titleInfo.firstChild(named: "author") else { return nil }
        let parts = ["first-name", "middle-name", "last-name", "nickname"]
            .compactMap { nonEmpty(author.firstChild(named: $0)?.allText) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func imageReference(_ node: XMLNode) -> String? {
        guard let href = node.attribute("href") ?? node.attribute("l:href") else { return nil }
        let id = href.hasPrefix("#") ? String(href.dropFirst()) : href
        return id.isEmpty ? nil : id
    }

    private static func parseBinaries(in root: XMLNode) -> [ParsedImage] {
        var images: [ParsedImage] = []
        for binary in root.children(named: "binary") {
            guard let id = binary.attribute("id"), !id.isEmpty else { continue }
            let payload = binary.allText
            guard let bytes = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]) else { continue }
            guard bytes.count > 32 else { continue }
            let contentType = (binary.attribute("content-type") ?? "").lowercased()
            let ext = fileExtension(contentType: contentType, id: id, bytes: bytes)
            images.append(ParsedImage(id: id, data: bytes, fileExtension: ext))
        }
        return images
    }

    private static func fileExtension(contentType: String, id: String, bytes: Data) -> String {
        switch contentType {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        default: break
        }
        let idExt = (id as NSString).pathExtension.lowercased()
        if !idExt.isEmpty, idExt.count <= 4 { return idExt }
        return ImageFormatSniffer.fileExtension(for: bytes)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
