import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A lightweight, namespace-agnostic XML element tree. OOXML parts and FB2
/// documents interleave prefixes (`w:`, `a:`, `r:`, `rss:`) depending on the
/// producer, so lookups compare local names only.
final class XMLNode {
    /// Ordered mix of literal text and child elements, so inline styling keeps
    /// its position relative to surrounding words (`Hello <b>bold</b> world`).
    /// `text`/`children` remain the aggregated views older parsers rely on.
    enum Content {
        case text(String)
        case element(XMLNode)
    }

    let name: String
    private(set) var attributes: [String: String]
    private(set) var children: [XMLNode]
    private(set) var text: String
    private(set) var content: [Content]

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
        self.children = []
        self.text = ""
        self.content = []
    }

    fileprivate func appendText(_ value: String) {
        text += value
        if case let .text(existing) = content.last {
            content[content.count - 1] = .text(existing + value)
        } else {
            content.append(.text(value))
        }
    }

    fileprivate func appendChild(_ node: XMLNode) {
        children.append(node)
        content.append(.element(node))
    }

    func children(named localName: String) -> [XMLNode] {
        children.filter { $0.name == localName }
    }

    func firstChild(named localName: String) -> XMLNode? {
        children.first { $0.name == localName }
    }

    /// Attribute lookup by local name (`val`, `w:val`, `r:id` → `id`).
    func attribute(_ localName: String) -> String? {
        if let direct = attributes[localName] { return direct }
        for (key, value) in attributes {
            let local = key.contains(":") ? String(key.split(separator: ":").last ?? "") : key
            if local == localName { return value }
        }
        return nil
    }

    /// Attribute lookup restricted to namespaced keys (`r:id`), which matters
    /// when an element also carries an un-namespaced attribute of the same local
    /// name — e.g. `<p:sldId id="256" r:id="rId2"/>`.
    func namespacedAttribute(_ localName: String) -> String? {
        for (key, value) in attributes where key.contains(":") {
            let local = String(key.split(separator: ":").last ?? "")
            if local == localName { return value }
        }
        return nil
    }

    /// Concatenation of this node's descendant text, preserving order.
    var allText: String {
        var result = ""
        appendAllText(to: &result)
        return result
    }

    private func appendAllText(to result: inout String) {
        result += text
        for child in children { child.appendAllText(to: &result) }
    }

    /// First descendant (depth-first) with the given local name, including self.
    func firstDescendant(named localName: String) -> XMLNode? {
        if name == localName { return self }
        for child in children {
            if let found = child.firstDescendant(named: localName) { return found }
        }
        return nil
    }

    /// All descendants (depth-first) with the given local name, including self.
    func descendants(named localName: String) -> [XMLNode] {
        var result: [XMLNode] = []
        if name == localName { result.append(self) }
        for child in children { result.append(contentsOf: child.descendants(named: localName)) }
        return result
    }
}

/// Streaming parser that materialises an `XMLNode` tree. Element names are
/// stored without their namespace prefix.
final class XMLTreeBuilder: NSObject, XMLParserDelegate {

    private var root: XMLNode?
    private var stack: [XMLNode] = []
    private var failure: Error?

    func parse(_ data: Data) throws -> XMLNode {
        root = nil
        stack.removeAll()
        failure = nil

        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = self
        let ok = parser.parse()

        if let failure { throw failure }
        guard ok, let root else {
            throw FileParseError.corruptFile("XML parse failed")
        }
        return root
    }

    static func stripPrefix(_ qualified: String) -> String {
        guard let colon = qualified.lastIndex(of: ":") else { return qualified }
        return String(qualified[qualified.index(after: colon)...])
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        let node = XMLNode(name: Self.stripPrefix(elementName), attributes: attributeDict)
        if let parent = stack.last {
            parent.appendChild(node)
        } else if root == nil {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.appendText(string)
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = FileParseError.corruptFile("XML: \(parseError.localizedDescription)") }
    }
}

/// Shared helpers for Office Open XML parts.
enum OOXMLSupport {

    static let maxPartBytes = 96 * 1024 * 1024

    static func parsePart(_ data: Data) throws -> XMLNode {
        try XMLTreeBuilder().parse(data)
    }

    /// Parses `data` as XML and returns the root, translating failures into a
    /// user-facing error naming the part.
    static func parsePart(_ data: Data, named part: String) throws -> XMLNode {
        guard data.count <= maxPartBytes else {
            throw FileParseError.fileTooLarge(part)
        }
        do {
            return try XMLTreeBuilder().parse(data)
        } catch {
            throw FileParseError.corruptFile(part)
        }
    }

    /// Reads the content-types part and returns the primary part path for the
    /// given OOXML content type (e.g. the document main part).
    static func primaryPart(in archive: ZipArchiveReader,
                            contentTypeSuffixes: [String]) throws -> String? {
        guard let contentTypes = archive.dataIfPresent("[Content_Types].xml"),
              let root = try? XMLTreeBuilder().parse(contentTypes) else { return nil }
        for override in root.children(named: "Override") {
            let type = override.attribute("ContentType") ?? ""
            guard contentTypeSuffixes.contains(where: { type.hasSuffix($0) }) else { continue }
            // OPC names start at the package root. ZIP members do not have
            // that leading slash. Never let a nested suffix stand in for a
            // missing declared member, even if a decoy comes first.
            guard let part = override.attribute("PartName") else {
                throw FileParseError.corruptFile("OOXML main part name")
            }
            let path = part.hasPrefix("/") ? String(part.dropFirst()) : part
            guard !path.isEmpty, !path.contains("\\"), !path.contains(":"),
                  path.split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw FileParseError.corruptFile("OOXML main part name")
            }
            let folded = path.lowercased()
            let matches = archive.entryNames.filter { $0.lowercased() == folded }
            guard let member = matches.first else { throw FileParseError.missingContent(path) }
            guard matches.count == 1 else { throw FileParseError.corruptFile("Ambiguous OOXML main part") }
            return member
        }
        return nil
    }
}
