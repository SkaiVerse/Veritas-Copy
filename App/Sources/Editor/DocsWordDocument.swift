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

    mutating func table(_ rows: [[String]]) throws {
        guard let columns = rows.first?.count, columns > 0, columns <= 63,
              rows.count <= 50000 / columns else { throw CollectionExportError.rendering }
        let width = Int((options.pageSizePoints.width - 108) * 20) / columns
        let borders = ["top", "left", "bottom", "right", "insideH", "insideV"].map {
            #"<w:\#($0) w:val="single" w:sz="4" w:color="D3D9DF"/>"#
        }.joined()
        let col = #"<w:gridCol w:w="\#(width)"/>"#
        var xml = #"<w:tbl><w:tblPr><w:tblW w:w="5000" w:type="pct"/><w:tblBorders>\#(borders)</w:tblBorders></w:tblPr>"#
        xml += "<w:tblGrid>" + String(repeating: col, count: columns) + "</w:tblGrid>"
        var budget = 16 * 1024 * 1024 - length
        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            guard row.count == columns else { throw CollectionExportError.rendering }
            xml += index == 0 ? "<w:tr><w:trPr><w:tblHeader/></w:trPr>" : "<w:tr>"
            for value in row {
                guard value.utf8.count <= budget else { throw CollectionExportError.rendering }
                let fill = index == 0 ? #"<w:shd w:fill="EFF2F5"/>"# : ""
                let text = Self.run(value, properties: index == 0 ? "<w:b/>" : "")
                let cell = #"<w:tc><w:tcPr><w:tcW w:w="\#(width)" w:type="dxa"/>\#(fill)</w:tcPr><w:p>\#(text)</w:p></w:tc>"#
                budget -= cell.utf8.count
                guard budget >= 0 else { throw CollectionExportError.rendering }
                xml += cell
            }
            xml += "</w:tr>"
        }
        try append(xml + "</w:tbl>")
        // Adjacent Word tables otherwise merge into one on edit.
        try append(#"<w:p><w:pPr><w:spacing w:after="0" w:line="20" w:lineRule="exact"/></w:pPr></w:p>"#)
    }

    private var pageNumbers = [UUID: Int]()
    private var destinations = Set<UUID>()
    private var linkCount = 0

    mutating func pageCard(_ id: UUID, name: String, depth: Int) throws {
        let n = pageNumbers.count + 1
        guard pageNumbers.updateValue(n, forKey: id) == nil else { throw CollectionExportError.rendering }
        let label = Self.run(name, properties: #"<w:color w:val="235C9F"/><w:u w:val="single"/>"#)
        let card = #"<w:bookmarkStart w:id="\#(2*n)" w:name="Card\#(n)"/><w:hyperlink w:anchor="Page\#(n)">\#(label)</w:hyperlink><w:bookmarkEnd w:id="\#(2*n)"/>"#
        try paragraph(card, depth: depth)
    }

    mutating func pageHeader(_ id: UUID, name: String, depth: Int, newPage: Bool) throws {
        guard let n = pageNumbers[id], destinations.insert(id).inserted else { throw CollectionExportError.rendering }
        if newPage { pageBreak() }
        let title = Self.run(name, properties: #"<w:b/><w:sz w:val="32"/>"#)
        let back = Self.run("  ↩", properties: #"<w:color w:val="235C9F"/>"#)
        let header = #"<w:bookmarkStart w:id="\#(2*n+1)" w:name="Page\#(n)"/>\#(title)<w:bookmarkEnd w:id="\#(2*n+1)"/><w:hyperlink w:anchor="Card\#(n)">\#(back)</w:hyperlink>"#
        try paragraph(header, depth: depth, heading: true)
    }

    mutating func link(_ title: String, url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host?.isEmpty == false, url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 8192, linkCount < 1000 else { throw DocsExportAssetError.unavailable }
        linkCount += 1
        let key = "link\(linkCount)"
        relations += #"<Relationship Id="\#(key)" Type="\#(Self.r)/hyperlink" Target="\#(Self.escape(url.absoluteString))" TargetMode="External"/>"#
        let label = Self.run(title + " — " + url.absoluteString, properties: #"<w:color w:val="235C9F"/><w:u w:val="single"/>"#)
        try paragraph(#"<w:hyperlink r:id="\#(key)">\#(label)</w:hyperlink>"#)
    }

    private var imageCount = 0
    private var mediaBytes = 0

    mutating func picture(_ image: UIImage?) throws {
        try Task.checkCancellation()
        guard let image, imageCount < 250, image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else { throw DocsExportAssetError.unavailable }
        let page = options.pageSizePoints
        let scale = min(1, CGFloat(page.width - 108) / image.size.width,
                       CGFloat(page.height - 144) / image.size.height)
        let x = max(1, Int((image.size.width * scale * 12700).rounded()))
        let y = max(1, Int((image.size.height * scale * 12700).rounded()))
        // Repaint the flattened result without original image metadata.
        let maxEdge = max(image.size.width, image.size.height)
        let shrink = min(1, 2048 / maxEdge)
        let bounds = CGRect(x: 0, y: 0, width: max(1, (image.size.width * shrink).rounded()),
                            height: max(1, (image.size.height * shrink).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: bounds.size, format: format).pngData { _ in
            image.draw(in: bounds)
        }
        guard !png.isEmpty, png.count <= 32 * 1024 * 1024 - mediaBytes else { throw CollectionExportError.rendering }
        mediaBytes += png.count
        imageCount += 1
        let id = imageCount
        let file = "media/figure\(id).png"
        parts.append(.init(path: "word/" + file, data: png))
        relations += #"<Relationship Id="figure\#(id)" Type="\#(Self.r)/image" Target="\#(file)"/>"#
        let picture = #"""
        <w:r><w:drawing>
        <wp:inline xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
                   xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
                   xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">
          <wp:extent cx="\#(x)" cy="\#(y)"/>
          <wp:docPr id="\#(id)" name="Figure \#(id)"/>
          <wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>
          <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
            <pic:pic>
              <pic:nvPicPr><pic:cNvPr id="\#(id)" name="Figure \#(id)"/><pic:cNvPicPr/></pic:nvPicPr>
              <pic:blipFill><a:blip r:embed="figure\#(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
              <pic:spPr>
                <a:xfrm><a:off x="0" y="0"/><a:ext cx="\#(x)" cy="\#(y)"/></a:xfrm>
                <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
              </pic:spPr>
            </pic:pic>
          </a:graphicData></a:graphic>
        </wp:inline>
        </w:drawing></w:r>
        """#
        try paragraph(picture)
    }

    struct Output: Sendable {
        let bytes: Data
        let preview: String
        let pictures: [Data]
    }

    private mutating func buildParts() throws -> [Part] {
        guard destinations.count == pageNumbers.count else { throw CollectionExportError.rendering }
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
        let content = #"<Types xmlns="\#(Self.types)"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="\#(Self.mime).document.main+xml"/>\#(extraType)</Types>"#
        let root = #"<Relationships xmlns="\#(Self.rels)"><Relationship Id="doc" Type="\#(Self.r)/officeDocument" Target="word/document.xml"/></Relationships>"#
        let links = #"<Relationships xmlns="\#(Self.rels)">\#(relations)</Relationships>"#
        let section = "<w:sectPr>" + footer + dimensions + margin + "</w:sectPr>"
        let xml = #"<w:document xmlns:w="\#(Self.w)" xmlns:r="\#(Self.r)"><w:body>\#(body)\#(section)</w:body></w:document>"#
        parts += [Part(path: "[Content_Types].xml", data: Data(content.utf8)),
                  Part(path: "_rels/.rels", data: Data(root.utf8)),
                  Part(path: "word/_rels/document.xml.rels", data: Data(links.utf8)),
                  Part(path: "word/document.xml", data: Data(xml.utf8))]
        return parts
    }

    mutating func finish() throws -> Output {
        let members = try buildParts()
        return try Self.readback(members, imageCount: imageCount)
    }

    mutating func preparePreview() async throws -> Output {
        let members = try buildParts()
        return try await Self.backgroundReadback(members, imageCount: imageCount)
    }

    nonisolated private static func backgroundReadback(_ parts: [Part], imageCount: Int) async throws -> Output {
        try readback(parts, imageCount: imageCount)
    }

    nonisolated private static func readback(_ parts: [Part], imageCount: Int) throws -> Output {
        let bytes = try DocsOutputArchive.encode(parts)
        let decoded = try DOCXParser.parse(bytes)
        guard decoded.images.count == imageCount else { throw DocsExportAssetError.unavailable }
        for (offset, image) in decoded.images.enumerated() {
            guard image.id == "figure\(offset + 1)", image.data == parts[offset].data else {
                throw DocsExportAssetError.unavailable
            }
        }
        return Output(bytes: bytes, preview: decoded.plainText, pictures: decoded.images.map(\.data))
    }
}

extension DocsExportPayload {
    /// Use the same whitelisted runs as print and HTML. Only an explicit
    /// web card can produce an external relationship.
    private func wordRuns(_ text: String, id: UUID?, done: Bool, heading: Bool) -> String {
        let face = UIFont.systemFont(ofSize: 14)
        let line = NSMutableAttributedString(string: text, attributes: [.font: face])
        source.emphasis(for: id, text: text, onto: line, base: face, selectionOnly: options.scope == .selection)
        let value = text as NSString
        var result = ""
        line.enumerateAttributes(in: NSRange(location: 0, length: line.length)) { attributes, range, _ in
            let traits = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            var properties = ""
            if traits.contains(.traitMonoSpace) {
                properties += #"<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New"/>"#
            }
            if traits.contains(.traitBold) || heading { properties += "<w:b/>" }
            if traits.contains(.traitItalic) { properties += "<w:i/>" }
            if done || attributes[.strikethroughStyle] != nil { properties += "<w:strike/>" }
            if heading { properties += #"<w:sz w:val="30"/>"# }
            if attributes[.underlineStyle] != nil { properties += #"<w:u w:val="single"/>"# }
            result += DocsWordDocument.run(value.substring(with: range), properties: properties)
        }
        return result
    }

    func wordDocument(directory: URL) throws -> DocsWordDocument {
        var writer = DocsWordDocument(options: options)
        if options.showTitle {
            try writer.paragraph(DocsWordDocument.run(title, properties: #"<w:b/><w:sz w:val="40"/>"#), heading: true)
        }
        for part in Self.printFragments(fragments) {
            try Task.checkCancellation()
            switch part {
            case .line(let text, let id, let done, let depth):
                let section = id.flatMap { source.rows[$0] }.map { source.snapshot.index.blocks[$0].kind == .section } ?? false
                try writer.paragraph(wordRuns(text, id: id, done: done, heading: section), depth: depth, heading: section)
            case .pageBreak: writer.pageBreak()
            case .pageCard(let id, let name, let depth):
                try writer.pageCard(id, name: name, depth: depth)
            case .pageSectionHeader(let id, let name, _, _, let depth, let newPage):
                try writer.pageHeader(id, name: name, depth: depth, newPage: newPage)
            case .table(let grid):
                guard grid.columns > 0, grid.columns <= 63, grid.rows > 0,
                      grid.rows <= 50000 / grid.columns else { throw CollectionExportError.rendering }
                let rows = (0..<grid.rows).map { row in
                    (0..<grid.columns).map { grid.cell(row: row, col: $0).text }
                }
                try writer.table(rows)
            case .collection(let link, _):
                guard options.includeCollectionPreviews, let view = previews[link.id] else {
                    throw DocsExportAssetError.unavailable
                }
                try writer.paragraph(DocsWordDocument.run(view.label, properties: "<w:b/>"), heading: true)
                try writer.table([view.headings] + view.records)
            case .image(let photo):
                try autoreleasepool { try writer.picture(Self.photo(photo, directory: directory)) }
                if let caption = photo.caption, !caption.isEmpty {
                    try writer.paragraph(DocsWordDocument.run(caption, properties: "<w:i/>"))
                }
            case .sketch(let sketch):
                try autoreleasepool { try writer.picture(Self.sketchImage(sketch, directory: directory)) }
                if !sketch.title.isEmpty { try writer.paragraph(DocsWordDocument.run(sketch.title)) }
            case .linkCard(let card):
                guard let url = card.validURL else { throw DocsExportAssetError.unavailable }
                try writer.link(card.displayTitle, url: url)
            case .file(let file):
                try writer.paragraph(DocsWordDocument.run("File: " + file.displayName))
            case .codeBlock(_, let code), .equationBlock(let code):
                try writer.paragraph(DocsWordDocument.run(code, properties: #"<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New"/>"#))
            case .whiteboardBadge(let name, _):
                try writer.paragraph(DocsWordDocument.run("Whiteboard: " + name))
            }
        }
        return writer
    }
}
