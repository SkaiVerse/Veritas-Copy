import UIKit
import PDFKit
import DocumentModel

/// One ordered, immutable list per scope for preview, copy, export and print.
@MainActor
struct DocsExportPayload {
    let source: DocsExportSource
    let options: DocsExportOptions
    let fragments: [DocsExportPlan.Fragment]
    let previews: [UUID: DocsExportRows]

    init(source: DocsExportSource, options: DocsExportOptions, includeSubpages: Bool,
         previews: [UUID: DocsExportRows]) {
        self.source = source
        self.options = options
        let included = source.fragments(options, includeSubpages: includeSubpages).filter {
            if case .collection = $0 { return options.includeCollectionPreviews }
            return true
        }
        fragments = included
        var scoped = [UUID: DocsExportRows]()
        for case .collection(let link, _) in included {
            guard let rows = previews[link.id], rows.collectionID == link.collectionID,
                  rows.viewID == link.viewID else { continue }
            scoped[link.id] = rows
        }
        self.previews = scoped
    }

    // Show Title also governs filenames, TextBundle directory names and print jobs.
    var title: String { options.showTitle ? source.title(options.scope) : "Document" }

    func pdf(directory: URL) -> Data {
        DocsExportRenderer.renderPDF(title: title, body: "", document: source.document, options: options,
                                     assetDirectory: directory, activePageID: source.pageID,
                                     payload: self)
    }

    /// Reuse PDF pagination so an image export includes media, tables and markup.
    /// Bound the bitmap and identify cropping explicitly in the preview.
    func png(directory: URL) -> DocsExportRenderer.ImageRenderResult? {
        png(from: pdf(directory: directory))
    }

    private func png(from bytes: Data) -> DocsExportRenderer.ImageRenderResult? {
        guard let doc = PDFDocument(data: bytes), let first = doc.page(at: 0) else { return nil }
        let spec = options.imageCanvasSize
        let size = first.bounds(for: .mediaBox).size
        let width = CGFloat(spec.width)
        let fitWidth = width / max(1, size.width)
        let fitHeight = CGFloat(spec.fixedHeight ?? Double.greatestFiniteMagnitude) / max(1, size.height)
        let scale = min(fitWidth, fitHeight)
        let sheet = min(ceil(size.height * scale), CGFloat(spec.fixedHeight ?? Double.greatestFiniteMagnitude))
        let total = sheet * CGFloat(doc.pageCount)
        let height = min(CGFloat(DocsExportBuilder.maxSafeImageHeightPoints),
                         CGFloat(spec.fixedHeight ?? max(spec.minHeight, Double(total))))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            DocsExportRenderer.printColors(source.document, options: options).paper.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let cg = context.cgContext
            let pageLimit = spec.fixedHeight == nil ? doc.pageCount : 1
            for i in 0..<pageLimit {
                let y = CGFloat(i) * sheet
                guard y < height, let page = doc.page(at: i) else { break }
                cg.saveGState()
                cg.translateBy(x: (width - size.width * scale) / 2, y: y + sheet)
                cg.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: cg)
                cg.restoreGState()
            }
        }
        return .init(image: image, wasTruncated: spec.fixedHeight == nil ? total > height : doc.pageCount > 1)
    }

    /// Prepare once in memory. Print, copy and sharing use the reviewed bytes.
    enum Artifact {
        case word(DocsWordDocument.Output)
        case pdf(Data)
        case image(Data, UIImage, Bool)
        case rich(Data, NSAttributedString)
        case text(String)

        var bytes: Data {
            switch self {
            case .word(let output): return output.bytes
            case .pdf(let data), .image(let data, _, _), .rich(let data, _): return data
            case .text(let value): return Data(value.utf8)
            }
        }
    }

    func render(directory: URL) throws -> Artifact {
        switch options.format {
        case .word:
            var writer = try wordDocument(directory: directory)
            return .word(try writer.finish())
        case .pdf, .image:
            var failed = false
            let bytes = DocsExportRenderer.renderPDF(title: title, body: "", document: source.document,
                options: options, assetDirectory: directory, activePageID: source.pageID, payload: self,
                onIncompleteRender: { failed = true })
            guard !failed else { throw DocsExportAssetError.unavailable }
            guard (PDFDocument(data: bytes)?.pageCount ?? 0) > 0 else { throw CollectionExportError.rendering }
            if options.format == .pdf { return .pdf(bytes) }
            guard let result = png(from: bytes), let data = result.image.pngData() else {
                throw CollectionExportError.rendering
            }
            return .image(data, result.image, result.wasTruncated)
        case .markdown: return .text(text(.markdown))
        case .html: return .text(text(.html))
        case .plainText: return .text(text(.plain))
        case .rtf:
            let rich = richText()
            let bytes = try rich.data(from: NSRange(location: 0, length: rich.length),
                                      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            let decoded = try NSAttributedString(data: bytes, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil)
            return .rich(bytes, decoded)
        }
    }

    enum Style { case plain, markdown, html }

    /// Build inline markup only from the same visible runs allowed into print.
    /// No original attachments, link targets or arbitrary document attributes.
    private func inlineText(_ value: String, id: UUID?, style: Style, skip: Int = 0) -> String {
        guard style != .plain else { return value }
        let face = UIFont.systemFont(ofSize: 14)
        let line = NSMutableAttributedString(string: value, attributes: [.font: face])
        source.emphasis(for: id, text: value, onto: line, base: face, selectionOnly: options.scope == .selection)
        let ns = value as NSString
        guard line.length > skip else { return "" }
        var result = ""
        var pending = ""
        var pendingBold = false
        var pendingItalic = false
        var pendingStruck = false
        var pendingUnderline = false
        func finishCode() {
            guard !pending.isEmpty else { return }
            var longest = 0, ticks = 0
            for byte in pending.utf8 {
                ticks = byte == 96 ? ticks + 1 : 0
                longest = max(longest, ticks)
            }
            let fence = String(repeating: "\u{60}", count: longest + 1)
            let pad = pending.hasPrefix("\u{60}") || pending.hasSuffix("\u{60}") ||
                (pending.hasPrefix(" ") && pending.hasSuffix(" ") && pending.contains(where: { $0 != " " }))
            let edge = pad ? " " : ""
            var span = fence + edge + pending + edge + fence
            if pendingBold { span = "**" + span + "**" }
            if pendingItalic { span = "*" + span + "*" }
            if pendingStruck { span = "~~" + span + "~~" }
            if pendingUnderline { span = "<u>" + span + "</u>" }
            result += span
            pending = ""
            pendingBold = false
            pendingItalic = false
            pendingStruck = false
            pendingUnderline = false
        }
        line.enumerateAttributes(in: NSRange(location: skip, length: line.length - skip)) { attrs, range, _ in
            let text = ns.substring(with: range)
            let traits = (attrs[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let struck = attrs[.strikethroughStyle] != nil
            let mono = traits.contains(.traitMonoSpace)
            let bold = traits.contains(.traitBold)
            let italic = traits.contains(.traitItalic)
            let underlined = attrs[.underlineStyle] != nil
            if style == .html {
                var run = DocsExportBuilder.escapeHTML(text)
                if mono { run = "<code>" + run + "</code>" }
                if bold { run = "<strong>" + run + "</strong>" }
                if italic { run = "<em>" + run + "</em>" }
                if struck { run = "<s>" + run + "</s>" }
                if underlined { run = "<u>" + run + "</u>" }
                result += run
            } else if mono && !text.contains(where: { $0.isNewline }) {
                if !pending.isEmpty && (pendingBold != bold || pendingItalic != italic ||
                    pendingStruck != struck || pendingUnderline != underlined) {
                    finishCode()
                }
                pendingBold = bold
                pendingItalic = italic
                pendingStruck = struck
                pendingUnderline = underlined
                pending += text
            } else {
                finishCode()
                // Markdown delimiters alongside whitespace can print literally.
                guard bold || italic || struck || underlined,
                      let start = text.firstIndex(where: { !$0.isWhitespace }),
                      let end = text.lastIndex(where: { !$0.isWhitespace }) else {
                    result += CollectionExport.escapeMarkdown(text)
                    return
                }
                result += CollectionExport.escapeMarkdown(String(text[..<start]))
                var run = CollectionExport.escapeMarkdown(String(text[start...end]))
                if bold { run = "**" + run + "**" }
                if italic { run = "*" + run + "*" }
                if struck { run = "~~" + run + "~~" }
                if underlined { run = "<u>" + run + "</u>" }
                result += run
                result += CollectionExport.escapeMarkdown(String(text[text.index(after: end)...]))
            }
        }
        finishCode()
        return result
    }

    /// YAML double-quoted scalar with the same bounds as `DocsExportBuilder.yamlQuoted`.
    private static func yamlQuoted(_ value: String) -> String {
        var output = [UInt16]()
        func add(_ string: String) { output.append(contentsOf: string.utf16) }
        for unit in value.utf16 {
            switch unit {
            case 0x22: add("\\\"")
            case 0x5C: add("\\\\")
            case 0x0A: add("\\n")
            case 0x0D: add("\\r")
            case 0x09: add("\\t")
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029:
                let hex = String(unit, radix: 16, uppercase: true)
                add("\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex)
            default: output.append(unit)
            }
        }
        return "\"" + String(decoding: output, as: UTF16.self) + "\""
    }

    func text(_ style: Style, assets: [UUID: String] = [:]) -> String {
        let html = style == .html, md = style == .markdown
        func escape(_ value: String) -> String {
            if html { return DocsExportBuilder.escapeHTML(value) }
            if md { return CollectionExport.escapeMarkdown(value) }
            return value
        }
        func table(_ headings: [String], _ data: [[String]]) -> String {
            let rows = [headings] + data
            if html {
                return "<table>" + rows.enumerated().map { i, row in
                    let tag = i == 0 ? "th" : "td"
                    return "<tr>" + row.map { "<\(tag)>\(escape($0))</\(tag)>" }.joined() + "</tr>"
                }.joined() + "</table>"
            }
            var lines = rows.map { row in "| " + row.map(escape).joined(separator: " | ") + " |" }
            if md { lines.insert("| " + Array(repeating: "---", count: headings.count).joined(separator: " | ") + " |", at: 1) }
            return lines.joined(separator: "\n")
        }
        var lines = [String]()
        func paragraph(_ value: String) {
            lines.append(html ? "<p>\(value)</p>" : value)
        }
        func heading(_ value: String, level: Int) {
            let label = escape(value)
            if html { lines.append("<h\(level)>\(label)</h\(level)>") }
            else { lines.append((md ? String(repeating: "#", count: level) + " " : "") + label) }
        }
        func asset(_ id: UUID, _ label: String, image: Bool) {
            if md, let path = assets[id] {
                lines.append((image ? "!" : "") + "[\(escape(label))](\(path))")
            } else { paragraph(escape(label)) }
        }
        if html {
            let palette = options.useDarkAppearance ? "background:#19191c;color:#f4f4f5" : "background:white;color:#181819"
            lines.append("""
            <!doctype html><html lang="en"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(options.showTitle ? escape(title) : "Document")</title>
            <style>body{font:16px/1.5 system-ui;max-width:48rem;margin:auto;padding:2rem;\(palette)}
            table{border-collapse:collapse}th,td{border:1px solid #999;padding:6px}a{color:#478cff}
            pre,p,td{white-space:pre-wrap;overflow-wrap:anywhere}.break{border:0;height:0;margin:0;break-after:page;page-break-after:always}</style></head><body>
            """)
        }
        if md && options.includeFrontmatter {
            let fmt = ISO8601DateFormatter()
            lines.append("---")
            if options.showTitle {
                lines.append("title: " + Self.yamlQuoted(title))
            }
            if options.scope == .wholeDocument {
                lines.append("created: " + fmt.string(from: source.document.createdAt))
                lines.append("modified: " + fmt.string(from: source.document.modifiedAt))
                if let day = source.document.dailyDate { lines.append("date: " + day.key) }
            }
            lines.append("scope: " + options.scope.rawValue)
            lines.append("---")
            lines = [lines.joined(separator: "\n")]
        }
        if options.showTitle {
            // The visible Markdown heading is separate from the YAML scalar.
            // Keep line breaks for escapeMarkdown and preserve emoji joiners.
            var visible = title
            if md {
                visible.unicodeScalars.removeAll { scalar in
                    switch scalar.value {
                    case 0x09...0x0D, 0x85: return false
                    case 0x00...0x1F, 0x7F...0x9F: return true
                    default: return false
                    }
                }
            }
            heading(visible, level: 1)
        }
        var anchors = [UUID: Int]()
        for fragment in fragments {
            switch fragment {
            case .line(let value, let id, let done, _):
                if md && (value.hasPrefix("○ ") || done) {
                    paragraph((done ? "- [x] " : "- [ ] ") + inlineText(value, id: id, style: style, skip: 2))
                } else {
                    let line = inlineText(value, id: id, style: style)
                    paragraph(html && done ? "<s>\(line)</s>" : line)
                }
            case .pageBreak: lines.append(html ? "<hr class=\"break\">" : (md ? "<!-- pagebreak -->" : "\u{000C}"))
            case .pageCard(let id, let name, _):
                let n = anchors.count + 1
                anchors[id] = n
                let label = escape(name)
                if html { paragraph("<a id=\"card-\(n)\" href=\"#page-\(n)\">\(label)</a>") }
                else if md { lines.append("<a id=\"card-\(n)\"></a>[\(label)](#page-\(n))") }
                else { paragraph("› " + label) }
            case .pageSectionHeader(let id, let name, _, let parent, let depth, _):
                if let n = anchors[id], html || md {
                    let back = escape("Back to " + (parent ?? "Parent"))
                    lines.append("<a id=\"page-\(n)\"></a>" + (html ? "<a href=\"#card-\(n)\">\(back)</a>" : "[\(back)](#card-\(n))"))
                }
                heading(name, level: min(6, max(2, depth + 2)))
            case .collection(let link, _):
                guard let preview = previews[link.id] else { paragraph(DocsExportRows.unavailable); continue }
                heading(preview.label, level: 3)
                lines.append(table(preview.headings, preview.records))
            case .table(let grid):
                let cells = (0..<grid.rows).map { row in
                    (0..<grid.columns).map { grid.cell(row: row, col: $0).text }
                }
                if let first = cells.first { lines.append(table(first, Array(cells.dropFirst()))) }
            case .file(let file): asset(file.id, "File: " + file.displayName, image: false)
            case .image(let photo): asset(photo.id, photo.caption.map { "Image: " + $0 } ?? "Image", image: true)
            case .sketch(let sketch): asset(sketch.id, "Sketch: " + sketch.title, image: true)
            case .linkCard(let card):
                let name = escape(card.displayTitle)
                if let url = card.validURL, html {
                    paragraph("<a href=\"\(escape(url.absoluteString))\">\(name)</a>")
                } else { paragraph(name + " — " + escape(card.urlString)) }
            case .codeBlock(let language, let source):
                if html { lines.append("<pre><code>\(escape(source))</code></pre>") }
                else if md {
                    let resolved = DocsCodeLanguage.fromLabelOrID(language)
                    lines.append(TextBlockContent.codeMarkdown(fence: resolved.fence, source: source))
                }
                else { lines.append(source) }
            case .equationBlock(let source):
                if md { lines.append(TextBlockContent.equation(source).markdown) }
                else { paragraph(escape(source)) }
            case .whiteboardBadge(let title, _): paragraph(escape("Whiteboard: " + title))
            }
        }
        if html { lines.append("</body></html>") }
        return lines.joined(separator: md ? "\n\n" : "\n")
    }

    func richText() -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        func append(_ value: String, font: UIFont, id: UUID? = nil) {
            let line = NSMutableAttributedString(string: value, attributes: [.font: font])
            source.emphasis(for: id, text: value, onto: line, base: font, selectionOnly: options.scope == .selection)
            result.append(line)
            result.append(NSAttributedString(string: "\n"))
        }
        if options.showTitle { append(title, font: .boldSystemFont(ofSize: 22)) }
        let body = UIFont.systemFont(ofSize: 14)
        for fragment in fragments {
            switch fragment {
            case .line(let text, let id, _, _): append(text, font: body, id: id)
            case .pageSectionHeader(_, let name, _, _, _, _): append(name, font: .boldSystemFont(ofSize: 18))
            case .codeBlock, .equationBlock:
                append(plain(fragment), font: .monospacedSystemFont(ofSize: 12, weight: .regular))
            case .table, .collection: append(plain(fragment), font: .monospacedSystemFont(ofSize: 11, weight: .regular))
            default: append(plain(fragment), font: body)
            }
        }
        return result
    }

    private func plain(_ fragment: DocsExportPlan.Fragment) -> String {
        switch fragment {
        case .pageBreak: return "\u{000C}"
        case .pageCard(_, let name, _): return "› " + name
        case .table(let table): return DocsExportBuilder.markdownTable(table)
        case .collection(let link, _): return previews[link.id]?.text ?? DocsExportRows.unavailable
        case .file(let file): return "File: " + file.displayName
        case .image(let image): return image.caption.map { "Image: " + $0 } ?? "Image"
        case .sketch(let sketch): return "Sketch: " + sketch.title
        case .linkCard(let link): return link.displayTitle + " — " + link.urlString
        case .codeBlock(_, let source), .equationBlock(let source): return source
        case .whiteboardBadge(let name, _): return "Whiteboard: " + name
        default: return ""
        }
    }
}
