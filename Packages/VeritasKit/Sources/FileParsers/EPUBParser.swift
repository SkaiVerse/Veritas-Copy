import Foundation

/// EPUB 2 / EPUB 3 reader.
///
/// An EPUB is a ZIP container with an OPF package (`metadata`, `manifest`,
/// `spine`) plus XHTML content documents. This reader resolves the spine in
/// reading order and maps each content document onto `ParsedBlock`s, so the App
/// layer decides how the book is laid out (today: paginated into a PDF).
///
/// The parser deliberately stays on Foundation + the shared `ZipArchiveReader`
/// and `XMLTreeBuilder` so it builds and unit-tests on macOS CI.
public enum EPUBParser {

    private static let maxBytes = 512 * 1024 * 1024

    // MARK: - Entry points

    /// Cheap container sniff so the importer can route `.epub` files and so
    /// mis-named payloads fail fast.
    public static func looksLikeEPUB(_ data: Data) -> Bool {
        guard ZipArchiveReader.looksLikeZip(data),
              let archive = try? ZipArchiveReader(data: data) else { return false }
        return archive.hasEntry("META-INF/container.xml")
    }

    public static func parse(_ data: Data) throws -> ParsedTextDocument {
        guard data.count <= maxBytes else {
            throw FileParseError.fileTooLarge("\(data.count / (1024 * 1024)) MB ebook")
        }

        let archive: ZipArchiveReader
        do {
            archive = try ZipArchiveReader(data: data)
        } catch {
            throw FileParseError.corruptFile("EPUB container")
        }

        // Adobe/Apple DRM wraps the content keys in META-INF/encryption.xml.
        if archive.hasEntry("META-INF/encryption.xml") {
            throw FileParseError.drmProtected
        }

        guard let opfPath = packagePath(in: archive) else {
            throw FileParseError.missingContent("EPUB package (OPF)")
        }
        guard let opfData = archive.dataIfPresent(opfPath) else {
            throw FileParseError.missingContent("EPUB package (OPF)")
        }
        let opf = try OOXMLSupport.parsePart(opfData, named: "EPUB OPF")
        let opfDir = directoryPath(of: opfPath)

        var context = Context(archive: archive, opfDir: opfDir)
        context.readManifest(from: opf)

        var document = ParsedTextDocument()
        readMetadata(from: opf, into: &document)
        document.coverImageID = context.coverImage(from: opf)?.id

        var blocks: [ParsedBlock] = []
        for path in context.spinePaths(from: opf) {
            guard let payload = archive.dataIfPresent(path) else { continue }
            let source = normalizedXHTML(payload)
            guard !source.isEmpty, let bytes = source.data(using: .utf8) else { continue }
            if let root = try? XMLTreeBuilder().parse(bytes),
               let body = root.firstDescendant(named: "body") {
                collectBlocks(from: body, baseDir: directoryPath(of: path), into: &blocks, context: &context)
            } else {
                // Non-well-formed XHTML (bad entities, unescaped ampersands) is
                // common in the wild, so degrade to tag-stripped paragraphs
                // instead of dropping the chapter.
                blocks.append(contentsOf: fallbackBlocks(from: source))
            }
        }

        if blocks.isEmpty {
            throw FileParseError.missingContent("EPUB text")
        }

        document.blocks = blocks
        document.images = context.orderedImages()
        return document
    }

    // MARK: - Container / package resolution

    /// Resolves the OPF path from `META-INF/container.xml`, falling back to a
    /// lone `*.opf` entry for non-standard producers.
    private static func packagePath(in archive: ZipArchiveReader) -> String? {
        if let containerData = archive.dataIfPresent("META-INF/container.xml"),
           let container = try? XMLTreeBuilder().parse(containerData),
           let rootfile = container.firstDescendant(named: "rootfile"),
           let fullPath = nonEmpty(rootfile.attribute("full-path")) {
            return cleanedHref(fullPath)
        }
        return archive.entryNames.first { $0.lowercased().hasSuffix(".opf") }
    }

    private static func readMetadata(from opf: XMLNode, into document: inout ParsedTextDocument) {
        guard let metadata = opf.firstDescendant(named: "metadata") else { return }
        document.title = nonEmpty(metadata.firstChild(named: "title")?.allText)
            ?? nonEmpty(metadata.firstDescendant(named: "title")?.allText)
        document.author = nonEmpty(metadata.firstChild(named: "creator")?.allText)
            ?? nonEmpty(metadata.firstDescendant(named: "creator")?.allText)
    }

    // MARK: - XHTML → blocks

    private static func collectBlocks(
        from node: XMLNode,
        baseDir: String,
        into blocks: inout [ParsedBlock],
        context: inout Context,
        listDepth: Int = 0
    ) {
        for child in node.children {
            switch child.name {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(child.name.dropFirst()) ?? 1
                let runs = inlineRuns(from: child)
                if !runs.isEmpty {
                    blocks.append(.heading(level: min(max(level, 1), 6), runs: runs))
                }

            case "p", "pre", "blockquote", "figcaption", "dt", "dd", "cite":
                let runs = inlineRuns(from: child)
                if !runs.isEmpty { blocks.append(.paragraph(runs)) }

            case "ul", "ol":
                for item in child.children(named: "li") {
                    appendListItem(
                        item,
                        ordered: child.name == "ol",
                        depth: listDepth,
                        baseDir: baseDir,
                        into: &blocks,
                        context: &context
                    )
                }

            case "li":
                appendListItem(
                    child,
                    ordered: false,
                    depth: listDepth,
                    baseDir: baseDir,
                    into: &blocks,
                    context: &context
                )

            case "table":
                for row in child.descendants(named: "tr") {
                    let cells = row.children
                        .filter { $0.name == "td" || $0.name == "th" }
                        .map { $0.allText.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !cells.isEmpty {
                        blocks.append(.paragraph([ParsedRun(text: cells.joined(separator: "\t"))]))
                    }
                }

            case "img":
                if let src = child.attribute("src"),
                   let image = context.image(href: src, baseDir: baseDir) {
                    blocks.append(.image(imageID: image.id))
                }

            case "image":
                // SVG `<image xlink:href="…"/>` (covered figure pages).
                if let href = child.attribute("href"),
                   let image = context.image(href: href, baseDir: baseDir) {
                    blocks.append(.image(imageID: image.id))
                }

            case "hr", "br", "script", "style", "head", "title", "meta", "link", "nav":
                continue

            default:
                if child.children.isEmpty {
                    let text = child.allText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { blocks.append(.paragraph([ParsedRun(text: text)])) }
                } else {
                    collectBlocks(
                        from: child,
                        baseDir: baseDir,
                        into: &blocks,
                        context: &context,
                        listDepth: listDepth
                    )
                }
            }
        }
    }

    private static func appendListItem(
        _ node: XMLNode,
        ordered: Bool,
        depth: Int,
        baseDir: String,
        into blocks: inout [ParsedBlock],
        context: inout Context
    ) {
        let runs = inlineRuns(from: node)
        if !runs.isEmpty {
            blocks.append(.listItem(ordered: ordered, depth: depth, runs: runs))
        }
        for nested in node.children where nested.name == "ul" || nested.name == "ol" {
            for item in nested.children(named: "li") {
                appendListItem(
                    item,
                    ordered: nested.name == "ol",
                    depth: depth + 1,
                    baseDir: baseDir,
                    into: &blocks,
                    context: &context
                )
            }
        }
    }

    // MARK: - Inline runs

    private static func inlineRuns(from node: XMLNode) -> [ParsedRun] {
        var runs: [ParsedRun] = []
        appendRuns(from: node, bold: false, italic: false, underline: false, into: &runs)
        return trimmedRuns(runs)
    }

    private static func appendRuns(
        from node: XMLNode,
        bold: Bool,
        italic: Bool,
        underline: Bool,
        into runs: inout [ParsedRun]
    ) {
        // Walk the interleaved content so inline styling keeps its place among
        // the surrounding words.
        for item in node.content {
            switch item {
            case let .text(value):
                if !value.isEmpty {
                    runs.append(ParsedRun(text: value, bold: bold, italic: italic, underline: underline))
                }
            case let .element(child):
                switch child.name {
                case "b", "strong":
                    appendRuns(from: child, bold: true, italic: italic, underline: underline, into: &runs)
                case "i", "em":
                    appendRuns(from: child, bold: bold, italic: true, underline: underline, into: &runs)
                case "u", "ins":
                    appendRuns(from: child, bold: bold, italic: italic, underline: true, into: &runs)
                case "br":
                    runs.append(ParsedRun(text: " ", bold: bold, italic: italic, underline: underline))
                case "img", "image":
                    continue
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

    // MARK: - XHTML normalisation

    private static func normalizedXHTML(_ data: Data) -> String {
        let decoded = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        var text = decoded
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return replacingNamedEntities(text)
    }

    /// HTML named entities that are not part of XML's five predefined entities
    /// make `XMLParser` reject otherwise valid EPUB chapters, so they are mapped
    /// to characters before parsing.
    private static let namedEntities: [String: String] = [
        "nbsp": "\u{00A0}", "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}",
        "shy": "\u{00AD}", "zwnj": "\u{200C}", "zwj": "\u{200D}",
        "ndash": "\u{2013}", "mdash": "\u{2014}", "hellip": "\u{2026}",
        "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
        "sbquo": "\u{201A}", "bdquo": "\u{201E}", "lsaquo": "\u{2039}", "rsaquo": "\u{203A}",
        "laquo": "\u{00AB}", "raquo": "\u{00BB}", "bull": "\u{2022}", "middot": "\u{00B7}",
        "dagger": "\u{2020}", "Dagger": "\u{2021}", "permil": "\u{2030}",
        "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "deg": "\u{00B0}",
        "plusmn": "\u{00B1}", "times": "\u{00D7}", "divide": "\u{00F7}",
        "frac12": "\u{00BD}", "frac14": "\u{00BC}", "frac34": "\u{00BE}",
        "sup2": "\u{00B2}", "sup3": "\u{00B3}",
        "iexcl": "\u{00A1}", "iquest": "\u{00BF}", "cent": "\u{00A2}", "pound": "\u{00A3}",
        "euro": "\u{20AC}", "yen": "\u{00A5}", "sect": "\u{00A7}", "para": "\u{00B6}",
        "micro": "\u{00B5}", "acute": "\u{00B4}", "uml": "\u{00A8}",
        "agrave": "\u{00E0}", "aacute": "\u{00E1}", "acirc": "\u{00E2}", "atilde": "\u{00E3}",
        "auml": "\u{00E4}", "aring": "\u{00E5}", "aelig": "\u{00E6}", "ccedil": "\u{00E7}",
        "egrave": "\u{00E8}", "eacute": "\u{00E9}", "ecirc": "\u{00EA}", "euml": "\u{00EB}",
        "igrave": "\u{00EC}", "iacute": "\u{00ED}", "icirc": "\u{00EE}", "iuml": "\u{00EF}",
        "ntilde": "\u{00F1}", "ograve": "\u{00F2}", "oacute": "\u{00F3}", "ocirc": "\u{00F4}",
        "otilde": "\u{00F5}", "ouml": "\u{00F6}", "oslash": "\u{00F8}", "ugrave": "\u{00F9}",
        "uacute": "\u{00FA}", "ucirc": "\u{00FB}", "uuml": "\u{00FC}", "yacute": "\u{00FD}",
        "yuml": "\u{00FF}", "szlig": "\u{00DF}"
    ]

    private static func replacingNamedEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var output = String()
        output.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&" else {
                output.append(character)
                index = text.index(after: index)
                continue
            }
            // Bound the scan so a stray '&' can never swallow the document, and
            // leave the five predefined entities (and numeric refs) untouched.
            let limit = text.index(index, offsetBy: 12, limitedBy: text.endIndex) ?? text.endIndex
            let nameStart = text.index(after: index)
            if let semicolon = text[index..<limit].firstIndex(of: ";"),
               let replacement = namedEntities[String(text[nameStart..<semicolon])] {
                output.append(replacement)
                index = text.index(after: semicolon)
            } else {
                output.append(character)
                index = nameStart
            }
        }
        return output
    }

    private static func fallbackBlocks(from text: String) -> [ParsedBlock] {
        var stripped = String()
        stripped.reserveCapacity(text.count)
        var insideTag = false
        for character in text {
            if character == "<" { insideTag = true; continue }
            if character == ">" { insideTag = false; stripped.append("\n"); continue }
            if !insideTag { stripped.append(character) }
        }
        return stripped
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { ParsedBlock.paragraph([ParsedRun(text: $0)]) }
    }

    // MARK: - Path helpers

    /// Directory portion of an archive-relative path (`""` at the root).
    static func directoryPath(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[path.startIndex..<slash])
    }

    /// Strips `#fragment` / `?query` and percent-decodes an href.
    static func cleanedHref(_ href: String) -> String {
        var value = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = value.firstIndex(of: "#") { value = String(value[value.startIndex..<hash]) }
        if let query = value.firstIndex(of: "?") { value = String(value[value.startIndex..<query]) }
        return value.removingPercentEncoding ?? value
    }

    /// Resolves an archive-relative reference, collapsing `.` and `..`.
    static func resolve(path: String, relativeTo directory: String) -> String {
        let cleaned = cleanedHref(path)
        var components: [String] = directory.isEmpty
            ? []
            : directory.split(separator: "/").map { String($0) }
        for part in cleaned.split(separator: "/", omittingEmptySubsequences: false) {
            switch part {
            case "", ".":
                continue
            case "..":
                if !components.isEmpty { components.removeLast() }
            default:
                components.append(String(part))
            }
        }
        return components.joined(separator: "/")
    }

    static func imageExtension(mediaType: String, path: String, data: Data) -> String {
        switch mediaType.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        default: break
        }
        let ext = (path as NSString).pathExtension.lowercased()
        if !ext.isEmpty, ext.count <= 4 { return ext }
        return ImageFormatSniffer.fileExtension(for: data)
    }

    static func isImagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp"].contains(ext)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Package context

    private struct ManifestItem {
        let id: String
        let href: String
        let mediaType: String
        let properties: String
        let path: String
    }

    private struct Context {
        let archive: ZipArchiveReader
        let opfDir: String
        var itemsByID: [String: ManifestItem] = [:]
        var itemsByPath: [String: ManifestItem] = [:]
        var imagesByID: [String: ParsedImage] = [:]
        var imageOrder: [String] = []

        mutating func readManifest(from opf: XMLNode) {
            guard let manifest = opf.firstDescendant(named: "manifest") else { return }
            for item in manifest.children(named: "item") {
                guard let id = item.attribute("id"), !id.isEmpty,
                      let href = item.attribute("href"), !href.isEmpty else { continue }
                let entry = ManifestItem(
                    id: id,
                    href: href,
                    mediaType: item.attribute("media-type") ?? "",
                    properties: item.attribute("properties") ?? "",
                    path: EPUBParser.resolve(path: href, relativeTo: opfDir)
                )
                itemsByID[id] = entry
                itemsByPath[entry.path] = entry
            }
        }

        func spinePaths(from opf: XMLNode) -> [String] {
            guard let spine = opf.firstDescendant(named: "spine") else { return [] }
            var paths: [String] = []
            for itemref in spine.children(named: "itemref") {
                guard let idref = itemref.attribute("idref"),
                      let item = itemsByID[idref] else { continue }
                paths.append(item.path)
            }
            return paths
        }

        mutating func coverImage(from opf: XMLNode) -> ParsedImage? {
            var coverItem: ManifestItem?
            // EPUB 2: <meta name="cover" content="manifest-item-id"/>
            if let metadata = opf.firstDescendant(named: "metadata") {
                for meta in metadata.children(named: "meta")
                where (meta.attribute("name") ?? "").lowercased() == "cover" {
                    if let content = meta.attribute("content"), let item = itemsByID[content] {
                        coverItem = item
                        break
                    }
                }
            }
            // EPUB 3: properties="cover-image"
            if coverItem == nil {
                coverItem = itemsByID.values.first {
                    $0.properties.split(separator: " ").contains(where: { $0 == "cover-image" })
                }
            }
            if coverItem == nil { coverItem = itemsByID["cover"] }
            guard let item = coverItem,
                  item.mediaType.hasPrefix("image/") || EPUBParser.isImagePath(item.path) else {
                return nil
            }
            return image(for: item)
        }

        mutating func image(for item: ManifestItem) -> ParsedImage? {
            if let existing = imagesByID[item.path] { return existing }
            guard let data = archive.dataIfPresent(item.path), data.count > 32 else { return nil }
            let image = ParsedImage(
                id: item.path,
                data: data,
                fileExtension: EPUBParser.imageExtension(
                    mediaType: item.mediaType,
                    path: item.path,
                    data: data
                )
            )
            imagesByID[item.path] = image
            imageOrder.append(item.path)
            return image
        }

        mutating func image(href: String, baseDir: String) -> ParsedImage? {
            let cleaned = EPUBParser.cleanedHref(href)
            guard !cleaned.isEmpty else { return nil }
            if let item = itemsByID[cleaned] { return image(for: item) }
            let path = EPUBParser.resolve(path: cleaned, relativeTo: baseDir)
            if let item = itemsByPath[path] { return image(for: item) }
            if let existing = imagesByID[path] { return existing }
            guard let data = archive.dataIfPresent(path), data.count > 32 else { return nil }
            let image = ParsedImage(
                id: path,
                data: data,
                fileExtension: EPUBParser.imageExtension(mediaType: "", path: path, data: data)
            )
            imagesByID[path] = image
            imageOrder.append(path)
            return image
        }

        mutating func orderedImages() -> [ParsedImage] {
            imageOrder.compactMap { imagesByID[$0] }
        }
    }
}
