import Foundation

/// Export target scope for modern Docs (`!classicToolbars`). Craft V29, V43.
public enum DocsExportScope: String, CaseIterable, Sendable {
    case wholeDocument
    case activePage
    case selection

    public var label: String {
        switch self {
        case .wholeDocument: return "Whole Doc"
        case .activePage: return "Current Page"
        case .selection: return "Selection"
        }
    }
}

/// Supported offline local export formats for modern Docs (`.docx` writing is honestly disclosed as unavailable).
public enum DocsExportFormat: String, CaseIterable, Sendable {
    case pdf
    case image
    case markdown
    case html
    case rtf
    case plainText

    public var label: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return "Image (PNG)"
        case .markdown: return "Markdown"
        case .html: return "HTML"
        case .rtf: return "RTF"
        case .plainText: return "Plain Text"
        }
    }

    public var fileExtension: String {
        switch self {
        case .pdf: return "pdf"
        case .image: return "png"
        case .markdown: return "md"
        case .html: return "html"
        case .rtf: return "rtf"
        case .plainText: return "txt"
        }
    }

    public var systemImage: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .markdown: return "doc.plaintext"
        case .html: return "chevron.left.forwardslash.chevron.right"
        case .rtf: return "doc.text"
        case .plainText: return "text.alignleft"
        }
    }
}

public enum DocsExportPaperSize: String, CaseIterable, Sendable {
    case letter
    case a4

    public var label: String {
        switch self {
        case .letter: return "US Letter"
        case .a4: return "A4"
        }
    }

    /// Base portrait dimensions in PDF points (72 dpi).
    public var portraitPoints: (width: Double, height: Double) {
        switch self {
        case .letter: return (612, 792)
        case .a4: return (595.2, 841.8)
        }
    }
}

public enum DocsExportOrientation: String, CaseIterable, Sendable {
    case portrait
    case landscape

    public var label: String {
        switch self {
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

public struct DocsExportOptions: Equatable, Sendable {
    public var scope: DocsExportScope
    public var format: DocsExportFormat
    public var paperSize: DocsExportPaperSize
    public var orientation: DocsExportOrientation
    public var showTitle: Bool
    public var showPageNumbers: Bool
    public var includeFrontmatter: Bool
    public var useDarkAppearance: Bool
    /// Private by default: never auto-includes Collection records unless explicitly enabled.
    public var includeCollectionPreviews: Bool

    public init(
        scope: DocsExportScope = .wholeDocument,
        format: DocsExportFormat = .pdf,
        paperSize: DocsExportPaperSize = .letter,
        orientation: DocsExportOrientation = .portrait,
        showTitle: Bool = true,
        showPageNumbers: Bool = true,
        includeFrontmatter: Bool = false,
        useDarkAppearance: Bool = false,
        includeCollectionPreviews: Bool = false
    ) {
        self.scope = scope
        self.format = format
        self.paperSize = paperSize
        self.orientation = orientation
        self.showTitle = showTitle
        self.showPageNumbers = showPageNumbers
        self.includeFrontmatter = includeFrontmatter
        self.useDarkAppearance = useDarkAppearance
        self.includeCollectionPreviews = includeCollectionPreviews
    }

    public var pageSizePoints: (width: Double, height: Double) {
        let base = paperSize.portraitPoints
        return orientation == .portrait ? base : (base.height, base.width)
    }
}

/// Pure Foundation builder for scoped Markdown, HTML, plain text, and truthful omission disclosures.
public enum DocsExportBuilder {
    public static func sanitizedFilename(title: String, format: DocsExportFormat) -> String {
        let raw = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = raw.isEmpty ? "Untitled Document" : raw
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = base.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let safe = cleaned.isEmpty ? "Untitled Document" : String(cleaned.prefix(80))
        return "\(safe).\(format.fileExtension)"
    }

    public static func buildPlainText(title: String, body: String, options: DocsExportOptions) -> String {
        var parts: [String] = []
        if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(title.trimmingCharacters(in: .whitespacesAndNewlines))
            parts.append("")
        }
        parts.append(body.replacingOccurrences(of: "\u{FFFC}", with: ""))
        return parts.joined(separator: "\n")
    }

    public static func buildMarkdown(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions
    ) -> String {
        var lines: [String] = []
        if options.includeFrontmatter {
            let fmt = ISO8601DateFormatter()
            let safeTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append("---")
            lines.append("title: \"\(safeTitle)\"")
            lines.append("created: \(fmt.string(from: document.createdAt))")
            lines.append("modified: \(fmt.string(from: document.modifiedAt))")
            if let day = document.dailyDate {
                lines.append("date: \(day.key)")
            }
            lines.append("scope: \(options.scope.rawValue)")
            lines.append("---")
            lines.append("")
        }
        if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# \(title.trimmingCharacters(in: .whitespacesAndNewlines))")
            lines.append("")
        }
        let cleanedBody = body.replacingOccurrences(of: "\u{FFFC}", with: "---")
        for rawLine in cleanedBody.components(separatedBy: .newlines) {
            if rawLine.hasPrefix("○ ") {
                lines.append("- [ ] " + rawLine.dropFirst(2))
            } else if rawLine.hasPrefix("☑ ") {
                lines.append("- [x] " + rawLine.dropFirst(2))
            } else {
                lines.append(rawLine)
            }
        }
        if options.scope == .wholeDocument {
            let files = document.docsFiles ?? []
            if !files.isEmpty {
                lines.append("")
                lines.append("## Attachments")
                for file in files {
                    lines.append("- \(file.displayName) (\(file.typeLabel), \(file.humanReadableSize))")
                }
            }
            let cards = document.docsLinkCards ?? []
            if !cards.isEmpty {
                lines.append("")
                lines.append("## Links")
                for card in cards {
                    let safeLabel = card.displayTitle.replacingOccurrences(of: "]", with: "\\]")
                    lines.append("- [\(safeLabel)](\(card.urlString))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func buildHTML(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions
    ) -> String {
        let bg = options.useDarkAppearance ? "#141416" : "#FFFFFF"
        let fg = options.useDarkAppearance ? "#F2F2F7" : "#111111"
        let muted = options.useDarkAppearance ? "#9A9AA0" : "#555555"
        var paragraphs: [String] = []
        if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            paragraphs.append("<h1>\(escapeHTML(title))</h1>")
        }
        let cleaned = body.replacingOccurrences(of: "\u{FFFC}", with: "")
        for line in cleaned.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if line.hasPrefix("○ ") {
                paragraphs.append("<p class=\"task\">&#9744; \(escapeHTML(String(line.dropFirst(2))))</p>")
            } else if line.hasPrefix("☑ ") {
                paragraphs.append("<p class=\"task done\">&#9745; <s>\(escapeHTML(String(line.dropFirst(2))))</s></p>")
            } else {
                paragraphs.append("<p>\(escapeHTML(line))</p>")
            }
        }
        if options.scope == .wholeDocument {
            let cards = document.docsLinkCards ?? []
            if !cards.isEmpty {
                paragraphs.append("<h2>Links</h2><ul>")
                for card in cards {
                    if let url = card.validURL {
                        paragraphs.append("<li><a href=\"\(escapeHTML(url.absoluteString))\">\(escapeHTML(card.displayTitle))</a></li>")
                    } else {
                        paragraphs.append("<li>\(escapeHTML(card.displayTitle))</li>")
                    }
                }
                paragraphs.append("</ul>")
            }
        }
        let docTitle = escapeHTML(title.isEmpty ? "Untitled Document" : title)
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>\(docTitle)</title>
        <style>
        body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: \(bg); color: \(fg); max-width: 720px; margin: 40px auto; padding: 0 24px; line-height: 1.55; }
        h1 { font-size: 2rem; margin-bottom: 1rem; }
        h2 { font-size: 1.25rem; margin-top: 2rem; }
        p { margin: 0.45rem 0; }
        .done { color: \(muted); }
        a { color: #0A84FF; }
        </style>
        </head>
        <body>
        \(paragraphs.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    /// Truthful disclosure list of elements that flatten, link locally, or stay omitted in static exports (V29 1:14, V43).
    public static func omissionWarnings(
        for document: VeritasDocument,
        options: DocsExportOptions
    ) -> [String] {
        var warnings: [String] = []
        let blocks = document.textBlocks ?? []
        let pageCount = blocks.filter { $0.kind == .page }.count
        if pageCount > 0 && options.scope != .wholeDocument {
            warnings.append("Nested pages outside the selected scope are excluded; internal links stay local to Veritas.")
        } else if pageCount > 0 {
            warnings.append("\(pageCount) nested page\(pageCount == 1 ? "" : "s") flatten inline; internal block links require Veritas.")
        }
        if blocks.contains(where: { if case .whiteboard = $0.content { return true }; return false }) {
            warnings.append("Embedded Whiteboards are referenced by title only; drawing contents stay out of ordinary exports.")
        }
        if document.tables.contains(where: { $0.columns > 8 }) {
            warnings.append("Wide tables (> 8 columns) may wrap or truncate in fixed-width PDF and PNG output.")
        }
        if document.images.contains(where: { $0.markupFilename != nil }) && (options.format == .markdown || options.format == .plainText || options.format == .html) {
            warnings.append("Photo markup drawings are omitted from text formats. Use PDF or PNG to preserve visuals.")
        }
        if !document.collectionReferences.isEmpty && !options.includeCollectionPreviews {
            warnings.append("\(document.collectionReferences.count) linked Collection\(document.collectionReferences.count == 1 ? "" : "s") omitted for privacy. Enable Collection Previews explicitly if needed.")
        }
        if let files = document.docsFiles, !files.isEmpty, options.format != .pdf {
            warnings.append("\(files.count) attached file\(files.count == 1 ? "" : "s") listed by name only; original binaries stay in Veritas.")
        }
        return warnings
    }

    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
