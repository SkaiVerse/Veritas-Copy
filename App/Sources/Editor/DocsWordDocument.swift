import UIKit
import DocumentModel
import FileParsers

/// WordprocessingML assembled from scoped export fragments. The package has
/// no document properties, revision history, source XML or local identifiers.
@MainActor
struct DocsWordDocument {
    typealias Part = DocsOutputArchive.Part
    private static let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    private static let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let rels = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let types = "http://schemas.openxmlformats.org/package/2006/content-types"
    private static let mime = "application/vnd.openxmlformats-officedocument.wordprocessingml"

    let options: DocsExportOptions
    private var body = ""
    private var relations = ""
    private var parts = [Part]()
    private var pendingBreak = false
    private var length = 0

    init(options: DocsExportOptions) { self.options = options }

    static func escape(_ text: String) -> String {
        DocsExportBuilder.escapeHTML(String(text.unicodeScalars.filter {
            $0.value == 9 || $0.value == 10 || $0.value == 13 ||
            ($0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF)
        }))
    }

    static func run(_ text: String, properties: String = "") -> String {
        let value = escape(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        let start = #"<w:t xml:space="preserve">"#
        let content = value.replacingOccurrences(of: "\n", with: "</w:t><w:br/>" + start)
            .replacingOccurrences(of: "\t", with: "</w:t><w:tab/>" + start)
        let style = properties.isEmpty ? "" : "<w:rPr>" + properties + "</w:rPr>"
        return "<w:r>" + style + start + content + "</w:t></w:r>"
    }

    mutating func pageBreak() { pendingBreak = !body.isEmpty }

    private mutating func append(_ xml: String) throws {
        try Task.checkCancellation()
        if pendingBreak {
            pendingBreak = false
            body += #"<w:p><w:r><w:br w:type="page"/></w:r></w:p>"#
            length += 48
        }
        guard xml.utf8.count <= 16 * 1024 * 1024 - length else { throw CollectionExportError.rendering }
        length += xml.utf8.count
        body += xml
    }

    mutating func paragraph(_ runs: String, depth: Int = 0, heading: Bool = false) throws {
        let indent = max(0, min(6, depth)) * 240
        let lead = heading ? "<w:keepNext/>" : ""
        let outline = heading ? #"<w:outlineLvl w:val="\#(max(0, min(8, depth)))"/>"# : ""
        let layout = #"<w:spacing w:after="140"/><w:ind w:left="\#(indent)"/>"#
        try append("<w:p><w:pPr>" + lead + layout + outline + "</w:pPr>" + runs + "</w:p>")
    }

    mutating func finish() throws -> (bytes: Data, preview: String) {
        let page = options.pageSizePoints
        let direction = options.orientation == .landscape ? "landscape" : "portrait"
        let dimensions = #"<w:pgSz w:w="\#(Int((page.width * 20).rounded()))" w:h="\#(Int((page.height * 20).rounded()))" w:orient="\#(direction)"/>"#
        let margin = #"<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080" w:header="540" w:footer="540" w:gutter="0"/>"#
        var footer = ""
        var extraType = ""
        if options.showPageNumbers {
            footer = #"<w:footerReference w:type="default" r:id="footer"/>"#
            extraType = #"<Override PartName="/word/footer1.xml" ContentType="\#(Self.mime).footer+xml"/>"#
            relations += #"<Relationship Id="footer" Type="\#(Self.r)/footer" Target="footer1.xml"/>"#
            let xml = #"<w:ftr xmlns:w="\#(Self.w)"><w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:fldSimple w:instr="PAGE"><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>"#
            parts.append(.init(path: "word/footer1.xml", data: Data(xml.utf8)))
        }
        let content = #"<Types xmlns="\#(Self.types)"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="\#(Self.mime).document.main+xml"/>\#(extraType)</Types>"#
        let root = #"<Relationships xmlns="\#(Self.rels)"><Relationship Id="doc" Type="\#(Self.r)/officeDocument" Target="word/document.xml"/></Relationships>"#
        let links = #"<Relationships xmlns="\#(Self.rels)">\#(relations)</Relationships>"#
        let section = "<w:sectPr>" + footer + dimensions + margin + "</w:sectPr>"
        let xml = #"<w:document xmlns:w="\#(Self.w)" xmlns:r="\#(Self.r)"><w:body>\#(body)\#(section)</w:body></w:document>"#
        parts += [Part(path: "[Content_Types].xml", data: Data(content.utf8)),
                  Part(path: "_rels/.rels", data: Data(root.utf8)),
                  Part(path: "word/_rels/document.xml.rels", data: Data(links.utf8)),
                  Part(path: "word/document.xml", data: Data(xml.utf8))]
        let bytes = try DocsOutputArchive.encode(parts)
        let decoded = try DOCXParser.parse(bytes)
        return (bytes, decoded.plainText)
    }
}
