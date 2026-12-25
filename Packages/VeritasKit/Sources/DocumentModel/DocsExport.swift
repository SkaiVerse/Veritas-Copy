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

/// Craft V29 (`0:24`) image-specific aspect options (8O.1 / G25).
public enum DocsExportImageAspect: String, CaseIterable, Sendable {
    case fitDocument
    case portrait
    case landscape
    case square

    public var label: String {
        switch self {
        case .fitDocument: return "Fit Document"
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        case .square: return "Square"
        }
    }
}

/// Craft V29 (`0:24`) font-size options for image export (8O.1 / G25).
public enum DocsExportFontSize: String, CaseIterable, Sendable {
    case small
    case regular
    case large

    public var label: String {
        switch self {
        case .small: return "Small"
        case .regular: return "Regular"
        case .large: return "Large"
        }
    }

    public var bodyPointSize: Double {
        switch self {
        case .small: return 14
        case .regular: return 17
        case .large: return 21
        }
    }

    public var titlePointSize: Double {
        switch self {
        case .small: return 24
        case .regular: return 30
        case .large: return 36
        }
    }
}

public struct DocsExportOptions: Equatable, Sendable {
    public var scope: DocsExportScope
    public var format: DocsExportFormat
    public var paperSize: DocsExportPaperSize
    public var orientation: DocsExportOrientation
    public var imageAspect: DocsExportImageAspect
    public var fontSize: DocsExportFontSize
    public var showTitle: Bool
    public var showCover: Bool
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
        imageAspect: DocsExportImageAspect = .fitDocument,
        fontSize: DocsExportFontSize = .regular,
        showTitle: Bool = true,
        showCover: Bool = true,
        showPageNumbers: Bool = true,
        includeFrontmatter: Bool = false,
        useDarkAppearance: Bool = false,
        includeCollectionPreviews: Bool = false
    ) {
        self.scope = scope
        self.format = format
        self.paperSize = paperSize
        self.orientation = orientation
        self.imageAspect = imageAspect
        self.fontSize = fontSize
        self.showTitle = showTitle
        self.showCover = showCover
        self.showPageNumbers = showPageNumbers
        self.includeFrontmatter = includeFrontmatter
        self.useDarkAppearance = useDarkAppearance
        self.includeCollectionPreviews = includeCollectionPreviews
    }

    public var pageSizePoints: (width: Double, height: Double) {
        let base = paperSize.portraitPoints
        return orientation == .portrait ? base : (base.height, base.width)
    }

    /// Computes PNG canvas size (width fixed by aspect; `nil` height means fit entire document).
    public var imageCanvasSize: (width: Double, minHeight: Double, fixedHeight: Double?) {
        switch imageAspect {
        case .fitDocument: return (820, 320, nil)
        case .portrait: return (820, 1025, 1025)
        case .landscape: return (1080, 675, 675)
        case .square: return (900, 900, 900)
        }
    }
}

/// Frozen scoped snapshot passed into `DocsExportSheet` so export NEVER silently falls back
/// to `wholeBody` after focus loss, pane switches, or selection clearing (8O.1 / G2 & G26).
public struct DocsExportScopedContent: Equatable, Sendable {
    public let title: String
    /// Body text with the page title **excluded** (G26: title renders at most once via `showTitle`).
    public let body: String
    public let isAvailable: Bool
    public let unavailableReason: String?

    public init(title: String, body: String, isAvailable: Bool = true, unavailableReason: String? = nil) {
        self.title = title
        self.body = body
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
    }

    public static func resolve(
        scope: DocsExportScope,
        documentTitle: String,
        wholeBody: String,
        activePageTitle: String?,
        activePageChildrenBody: String?,
        selectedText: String?,
        selectedBlockLines: [String]?
    ) -> DocsExportScopedContent {
        switch scope {
        case .wholeDocument:
            return DocsExportScopedContent(
                title: documentTitle.isEmpty ? "Untitled Document" : documentTitle,
                body: wholeBody,
                isAvailable: true
            )
        case .activePage:
            guard let pageTitle = activePageTitle, let childrenBody = activePageChildrenBody else {
                return DocsExportScopedContent(
                    title: activePageTitle ?? documentTitle,
                    body: "",
                    isAvailable: false,
                    unavailableReason: "Active page snapshot is no longer available. Reopen Export from that page."
                )
            }
            return DocsExportScopedContent(
                title: pageTitle.isEmpty ? "Untitled Page" : pageTitle,
                body: childrenBody,
                isAvailable: true
            )
        case .selection:
            if let lines = selectedBlockLines, !lines.isEmpty {
                return DocsExportScopedContent(
                    title: "\(documentTitle.isEmpty ? "Document" : documentTitle) (Selection)",
                    body: lines.joined(separator: "\n"),
                    isAvailable: true
                )
            }
            guard let sel = selectedText, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return DocsExportScopedContent(
                    title: "\(documentTitle.isEmpty ? "Document" : documentTitle) (Selection)",
                    body: "",
                    isAvailable: false,
                    unavailableReason: "Selection is empty or no longer available. Export stopped to avoid sharing unselected content."
                )
            }
            return DocsExportScopedContent(
                title: "\(documentTitle.isEmpty ? "Document" : documentTitle) (Selection)",
                body: sel,
                isAvailable: true
            )
        }
    }
}

/// Pure Foundation builder for scoped Markdown, HTML, plain text, and truthful omission disclosures.
public enum DocsExportBuilder {
    /// Maximum PNG pixel height budget before tiling/warning (replaces silent 2200 pt truncation, G3).
    public static let maxSafeImageHeightPoints: Double = 10_000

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
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.showTitle && !trimmedTitle.isEmpty {
            parts.append(trimmedTitle)
            if !body.isEmpty { parts.append("") }
        }
        if !body.isEmpty {
            parts.append(body.replacingOccurrences(of: "\u{FFFC}", with: ""))
        }
        return parts.joined(separator: "\n")
    }

    public static func buildMarkdown(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        collectionSummaries: [String] = []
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
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.showTitle && !trimmedTitle.isEmpty {
            lines.append("# \(trimmedTitle)")
            lines.append("")
        }
        let cleanedBody = body.replacingOccurrences(of: "\u{FFFC}", with: "---")
        if !cleanedBody.isEmpty {
            for rawLine in cleanedBody.components(separatedBy: .newlines) {
                if rawLine.hasPrefix("○ ") {
                    lines.append("- [ ] " + rawLine.dropFirst(2))
                } else if rawLine.hasPrefix("☑ ") {
                    lines.append("- [x] " + rawLine.dropFirst(2))
                } else {
                    lines.append(rawLine)
                }
            }
        }
        if options.scope == .wholeDocument {
            if !document.tables.isEmpty {
                for (idx, table) in document.tables.enumerated() {
                    lines.append("")
                    lines.append("## Table \(idx + 1)")
                    lines.append(markdownTable(table))
                }
            }
            if options.includeCollectionPreviews && !document.collectionReferences.isEmpty {
                lines.append("")
                lines.append("## Collections")
                if collectionSummaries.isEmpty {
                    for ref in document.collectionReferences {
                        lines.append("- Linked Collection (\(ref.collectionID.uuidString.prefix(8))) — preview unavailable")
                    }
                } else {
                    for summary in collectionSummaries {
                        lines.append(summary)
                    }
                }
            }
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

    public static func markdownTable(_ table: VeritasTableObject) -> String {
        let rows = max(1, table.rows)
        let cols = max(1, table.columns)
        var out: [String] = []
        for r in 0..<rows {
            var cells: [String] = []
            for c in 0..<cols {
                let raw = table.cell(row: r, col: c).text
                cells.append(raw.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " "))
            }
            out.append("| " + cells.joined(separator: " | ") + " |")
            if r == 0 {
                out.append("| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |")
            }
        }
        return out.joined(separator: "\n")
    }

    public static func buildHTML(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        collectionSummaries: [String] = []
    ) -> String {
        let bg = options.useDarkAppearance ? "#141416" : "#FFFFFF"
        let fg = options.useDarkAppearance ? "#F2F2F7" : "#111111"
        let muted = options.useDarkAppearance ? "#9A9AA0" : "#555555"
        var paragraphs: [String] = []
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.showTitle && !trimmedTitle.isEmpty {
            paragraphs.append("<h1>\(escapeHTML(trimmedTitle))</h1>")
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
            if !document.tables.isEmpty {
                for table in document.tables {
                    paragraphs.append("<table>")
                    for r in 0..<max(1, table.rows) {
                        let tag = (r == 0 && table.hasHeaderRow) ? "th" : "td"
                        var rowHTML = "<tr>"
                        for c in 0..<max(1, table.columns) {
                            rowHTML += "<\(tag)>\(escapeHTML(table.cell(row: r, col: c).text))</\(tag)>"
                        }
                        rowHTML += "</tr>"
                        paragraphs.append(rowHTML)
                    }
                    paragraphs.append("</table>")
                }
            }
            if options.includeCollectionPreviews && !document.collectionReferences.isEmpty {
                paragraphs.append("<h2>Collections</h2>")
                if collectionSummaries.isEmpty {
                    paragraphs.append("<p class=\"done\">Linked Collections included — preview data unavailable.</p>")
                } else {
                    for summary in collectionSummaries {
                        paragraphs.append("<pre>\(escapeHTML(summary))</pre>")
                    }
                }
            }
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
        let docTitle = escapeHTML(trimmedTitle.isEmpty ? "Untitled Document" : trimmedTitle)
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
        table { border-collapse: collapse; width: 100%; margin: 1rem 0; }
        th, td { border: 1px solid #8884; padding: 6px 8px; text-align: left; }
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
        options: DocsExportOptions,
        collectionPreviewAvailable: Bool = false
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
        if !document.collectionReferences.isEmpty {
            if !options.includeCollectionPreviews {
                warnings.append("\(document.collectionReferences.count) linked Collection\(document.collectionReferences.count == 1 ? "" : "s") omitted for privacy. Enable Collection Previews explicitly if needed.")
            } else if !collectionPreviewAvailable {
                warnings.append("Collection previews were requested, but preview rows could not be loaded for this scope; references are listed by ID only.")
            }
        }
        if let files = document.docsFiles, !files.isEmpty, options.format != .pdf {
            warnings.append("\(files.count) attached file\(files.count == 1 ? "" : "s") listed by name only; original binaries stay in Veritas.")
        }
        if let sketches = document.docsSketches, !sketches.isEmpty, options.format != .pdf {
            warnings.append("\(sketches.count) sketch\(sketches.count == 1 ? "" : "es") omitted from non-PDF formats.")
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

/// Offline portable TextBundle v2 payload descriptor (`info.json`, `text.md`, collision-safe `assets/` map) (8O.7 / G20).
/// `.docx` writing remains explicitly gated pending owner approval.
public struct DocsTextBundleManifest: Equatable, Sendable {
    public struct AssetEntry: Equatable, Sendable {
        public let sourceFilename: String
        public let bundleRelativePath: String
    }

    public let infoJSON: String
    public let markdown: String
    public let assets: [AssetEntry]

    public static func build(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions
    ) -> DocsTextBundleManifest {
        var usedNames = Set<String>()
        var assets = [AssetEntry]()

        func register(source: String, preferredName: String) -> String {
            let trimmed = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
            let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            let raw = (trimmed.isEmpty ? source : trimmed).components(separatedBy: invalid).joined(separator: "-")
            let ns = raw as NSString
            let stem = ns.deletingPathExtension.isEmpty ? "asset" : ns.deletingPathExtension
            let ext = ns.pathExtension
            var candidate = ext.isEmpty ? stem : "\(stem).\(ext)"
            var suffix = 2
            while !usedNames.insert(candidate.lowercased()).inserted {
                candidate = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                suffix += 1
            }
            let relative = "assets/\(candidate)"
            assets.append(AssetEntry(sourceFilename: source, bundleRelativePath: relative))
            return relative
        }

        var md = DocsExportBuilder.buildMarkdown(title: title, body: body, document: document, options: options)
        if options.scope == .wholeDocument {
            var assetLines = [String]()
            for img in document.images {
                let rel = register(source: img.assetFilename, preferredName: img.assetFilename)
                let alt = (img.caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                assetLines.append("![\(alt.isEmpty ? "Image" : alt)](\(rel))")
            }
            for file in document.docsFiles ?? [] {
                let rel = register(source: file.assetFilename, preferredName: file.displayName)
                assetLines.append("- [\(file.displayName)](\(rel))")
            }
            if !assetLines.isEmpty {
                md += "\n\n" + assetLines.joined(separator: "\n")
            }
        }

        let info = """
        {
          "version": 2,
          "type": "net.daringfireball.markdown",
          "transient": false,
          "creatorIdentifier": "com.veritas.notes"
        }
        """
        return DocsTextBundleManifest(infoJSON: info, markdown: md, assets: assets)
    }
}
