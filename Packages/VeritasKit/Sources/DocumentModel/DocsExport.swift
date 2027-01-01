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

/// Supported offline local export formats for modern Docs.
public enum DocsExportFormat: String, CaseIterable, Sendable {
    case pdf
    case image
    case markdown
    case html
    case word
    case rtf
    case plainText

    public var label: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return "Image (PNG)"
        case .markdown: return "Markdown"
        case .html: return "HTML"
        case .word: return "Word (.docx)"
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
        case .word: return "docx"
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
        case .word: return "doc.richtext"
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
    /// Review-only option for PDF and rendered images. Dark appearance takes priority.
    public var usePageColors = false
    /// Private by default: never auto-includes Collection records unless explicitly enabled.
    public var includeCollectionPreviews: Bool
    /// Matches Craft Apple default (OFF): forces each nested subpage to start on a fresh PDF sheet.
    public var newPagePerSubpage: Bool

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
        includeCollectionPreviews: Bool = false,
        newPagePerSubpage: Bool = false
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
        self.newPagePerSubpage = newPagePerSubpage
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
        var invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        invalid.formUnion(.newlines)
        invalid.insert(charactersIn: "\u{0}"..."\u{1F}")
        invalid.insert(charactersIn: "\u{7F}"..."\u{9F}")
        invalid.insert(charactersIn: "\u{202A}"..."\u{202E}")
        invalid.insert(charactersIn: "\u{2066}"..."\u{2069}")
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "."))
        let cleaned = base.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: edges)
        // Leave room for the bundle suffix. Never split a family emoji or combining sequence.
        var stem = ""
        var bytes = 0
        for character in cleaned.prefix(80) {
            let count = String(character).utf8.count
            guard count <= 200 - bytes else { break }
            stem.append(character)
            bytes += count
        }
        let trimmed = stem.trimmingCharacters(in: edges)
        let safe = trimmed.isEmpty ? "Untitled Document" : trimmed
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
            let safeTitle = yamlQuoted(title)
            lines.append("---")
            lines.append("title: \(safeTitle)")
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
                    lines.append("- Linked Collection preview unavailable")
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
            let cards = (document.docsLinkCards ?? []).filter { $0.validURL != nil }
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
            let cards = (document.docsLinkCards ?? []).filter { $0.validURL != nil }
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
                warnings.append("Collection previews were requested, but preview rows could not be loaded for this scope; unavailable previews are labeled.")
            }
        }
        if let files = document.docsFiles, !files.isEmpty, options.format != .pdf {
            warnings.append("\(files.count) attached file\(files.count == 1 ? "" : "s") listed by name only; original binaries stay in Veritas.")
        }
        let sketchesOmitted = [DocsExportFormat.markdown, .html, .rtf, .plainText].contains(options.format)
        if let sketches = document.docsSketches, !sketches.isEmpty, sketchesOmitted {
            warnings.append("\(sketches.count) sketch\(sketches.count == 1 ? "" : "es") omitted from text formats.")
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

/// Pure Foundation, frozen, occurrence-ordered scoped export plan (8P.5 / P06 / X01 / X02 / R07–R09).
/// Ensures every block, nested page, hard break, table, image, file, sketch, link card, and Collection
/// renders in exact owning order and strictly inside `summary.allowedBlockIDs`.
public struct DocsExportPlan: Equatable, Sendable {
    public enum Target: Hashable, Sendable {
        case root
        case page(UUID)
    }

    public enum Fragment: Equatable, Sendable {
        case line(text: String, blockID: UUID?, isDone: Bool, depth: Int)
        case pageBreak(blockID: UUID?)
        case pageCard(pageID: UUID, title: String, depth: Int)
        case pageSectionHeader(
            pageID: UUID,
            title: String,
            parentTarget: Target?,
            parentTitle: String?,
            depth: Int,
            forcesNewPage: Bool
        )
        case table(VeritasTableObject)
        case image(VeritasImageObject)
        case file(DocsFileAttachment)
        case sketch(DocsSketchObject)
        case linkCard(DocsRichLinkCard)
        case collection(CollectionReference, index: Int)
        case codeBlock(language: String, source: String)
        case equationBlock(source: String)
        case whiteboardBadge(title: String, targetID: UUID)
    }

    public struct Summary: Equatable, Sendable {
        public let allowedBlockIDs: Set<UUID>
        public let includedPageIDs: [UUID]
        public let hasNestedPages: Bool
        public let hardBreakCount: Int
        public let excludedPageCount: Int
    }

    public let fragments: [Fragment]
    public let summary: Summary

    private static func cleanLine(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FFFC}", with: "---")
            .trimmingCharacters(in: .newlines)
    }

    private static func appendFlatBody(_ body: String, into fragments: inout [Fragment]) {
        let cleaned = body.replacingOccurrences(of: "\u{FFFC}", with: "")
        for rawLine in cleaned.components(separatedBy: .newlines) {
            fragments.append(.line(text: rawLine, blockID: nil, isDone: rawLine.hasPrefix("☑ "), depth: 0))
        }
    }

    public static func build(
        document: VeritasDocument,
        title: String,
        body: String,
        scope: DocsExportScope,
        activePageID: UUID? = nil,
        selectedText: String? = nil,
        selectedBlockLines: [String]? = nil,
        newPagePerSubpage: Bool = false,
        includeCollectionPreviews: Bool = false,
        includeSubpages: Bool = true
    ) -> DocsExportPlan {
        // Selection scope fails closed: never attaches whole-doc media or sibling blocks.
        if scope == .selection {
            var fragments = [Fragment]()
            if let lines = selectedBlockLines, !lines.isEmpty {
                for line in lines {
                    let clean = line.replacingOccurrences(of: "\u{FFFC}", with: "")
                    fragments.append(.line(text: clean, blockID: nil, isDone: clean.hasPrefix("☑ "), depth: 0))
                }
            } else if let selectedText, !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appendFlatBody(selectedText, into: &fragments)
            }
            return DocsExportPlan(
                fragments: fragments,
                summary: Summary(
                    allowedBlockIDs: [],
                    includedPageIDs: [],
                    hasNestedPages: false,
                    hardBreakCount: 0,
                    excludedPageCount: 0
                )
            )
        }

        // Check if structured block metadata aligns with `body`.
        let blocks = document.textBlocks ?? []
        let index = TextBlockIndex(body, saved: blocks.isEmpty ? nil : blocks)
        let hasAlignedTree = !blocks.isEmpty && blocks.count == index.starts.count && index.blocks == blocks

        // No page or root-only export can safely use an unverified full-body fallback.
        if !hasAlignedTree && (scope == .activePage || (!includeSubpages && !blocks.isEmpty)) {
            return DocsExportPlan(fragments: [], summary: Summary(
                allowedBlockIDs: [], includedPageIDs: [], hasNestedPages: false,
                hardBreakCount: 0, excludedPageCount: blocks.filter { $0.kind == .page }.count))
        }

        if !hasAlignedTree {
            // Legacy flat whole document with no reliable paragraph ownership.
            var fragments = [Fragment]()
            appendFlatBody(body, into: &fragments)
            if scope == .wholeDocument {
                for table in document.tables { fragments.append(.table(table)) }
                if includeCollectionPreviews {
                    for (i, ref) in document.collectionReferences.enumerated() {
                        fragments.append(.collection(ref, index: i))
                    }
                }
                for img in document.images { fragments.append(.image(img)) }
                for file in document.docsFiles ?? [] { fragments.append(.file(file)) }
                for sketch in document.docsSketches ?? [] { fragments.append(.sketch(sketch)) }
                for card in document.docsLinkCards ?? [] where card.validURL != nil {
                    fragments.append(.linkCard(card))
                }
            }
            return DocsExportPlan(
                fragments: fragments,
                summary: Summary(
                    allowedBlockIDs: [],
                    includedPageIDs: [],
                    hasNestedPages: false,
                    hardBreakCount: 0,
                    excludedPageCount: 0
                )
            )
        }

        // Determine root range & strictly scoped `allowedBlockIDs`.
        let rootStart: Int
        let rootEnd: Int
        let activeRow: Int?
        if scope == .activePage {
            guard let activePageID, let row = blocks.firstIndex(where: { $0.id == activePageID && $0.kind == .page }) else {
                // Fail closed: unknown activePageID never leaks media or sibling pages.
                return DocsExportPlan(
                    fragments: [],
                    summary: Summary(
                        allowedBlockIDs: [],
                        includedPageIDs: [],
                        hasNestedPages: false,
                        hardBreakCount: 0,
                        excludedPageCount: blocks.filter { $0.kind == .page }.count
                    )
                )
            }
            activeRow = row
            rootStart = row + 1
            rootEnd = index.end(of: row)
        } else {
            activeRow = nil
            rootStart = 0
            rootEnd = blocks.count
        }

        var allowed = Set<UUID>()
        if let activeRow { allowed.insert(blocks[activeRow].id) }
        var cursor = rootStart
        while cursor < rootEnd {
            if !includeSubpages && blocks[cursor].kind == .page {
                cursor = index.end(of: cursor)
            } else {
                allowed.insert(blocks[cursor].id)
                cursor += 1
            }
        }

        let nsBody = body as NSString
        func lineText(_ row: Int) -> String {
            cleanLine(nsBody.substring(with: index.range(row)))
        }

        func ownerID(forAnchoredOffset offset: Int?) -> UUID? {
            guard let offset, offset >= 0, offset <= index.length else { return nil }
            return blocks[index.index(at: offset)].id
        }

        // Map strictly in-scope owned attachments by owning block ID; unowned items stay root-only.
        var tablesByBlock = [UUID: [VeritasTableObject]]()
        var orphanTables = [VeritasTableObject]()
        for table in document.tables {
            if table.isAnchored, let owner = ownerID(forAnchoredOffset: table.anchorCharIndex) {
                if allowed.contains(owner) { tablesByBlock[owner, default: []].append(table) }
            } else if scope == .wholeDocument && (includeSubpages || table.placement == .floating) {
                orphanTables.append(table)
            }
        }

        var imagesByBlock = [UUID: [VeritasImageObject]]()
        var orphanImages = [VeritasImageObject]()
        for img in document.images {
            if img.isAnchored, let owner = ownerID(forAnchoredOffset: img.anchorCharIndex) {
                if allowed.contains(owner) { imagesByBlock[owner, default: []].append(img) }
            } else if scope == .wholeDocument && (includeSubpages || img.placement == .floating) {
                orphanImages.append(img)
            }
        }

        var collectionsByBlock = [UUID: [(CollectionReference, Int)]]()
        var orphanCollections = [(CollectionReference, Int)]()
        if includeCollectionPreviews {
            for (i, ref) in document.collectionReferences.enumerated() {
                if case .text(let offset) = ref.placement?.anchor, let owner = ownerID(forAnchoredOffset: offset) {
                    if allowed.contains(owner) { collectionsByBlock[owner, default: []].append((ref, i)) }
                } else if scope == .wholeDocument {
                    // A stale text offset cannot prove ownership when child pages are excluded.
                    if !includeSubpages, case .text = ref.placement?.anchor { continue }
                    orphanCollections.append((ref, i))
                }
            }
        }

        var filesByBlock = [UUID: [DocsFileAttachment]]()
        var orphanFiles = [DocsFileAttachment]()
        for file in document.docsFiles ?? [] {
            if let owner = file.blockID, allowed.contains(owner) {
                filesByBlock[owner, default: []].append(file)
            } else if scope == .wholeDocument && (file.blockID == nil || (includeSubpages && !blocks.contains(where: { $0.id == file.blockID }))) {
                orphanFiles.append(file)
            }
        }

        var sketchesByBlock = [UUID: [DocsSketchObject]]()
        var orphanSketches = [DocsSketchObject]()
        for sketch in document.docsSketches ?? [] {
            if let owner = sketch.blockID, allowed.contains(owner) {
                sketchesByBlock[owner, default: []].append(sketch)
            } else if scope == .wholeDocument && (sketch.blockID == nil || (includeSubpages && !blocks.contains(where: { $0.id == sketch.blockID }))) {
                orphanSketches.append(sketch)
            }
        }

        var linksByBlock = [UUID: [DocsRichLinkCard]]()
        var orphanLinks = [DocsRichLinkCard]()
        for card in document.docsLinkCards ?? [] where card.validURL != nil {
            if let owner = card.blockID, allowed.contains(owner) {
                linksByBlock[owner, default: []].append(card)
            } else if scope == .wholeDocument && (card.blockID == nil || (includeSubpages && !blocks.contains(where: { $0.id == card.blockID }))) {
                orphanLinks.append(card)
            }
        }

        var fragments = [Fragment]()
        var includedPages = [UUID]()
        var visitedPages = Set<UUID>()
        var hardBreaks = 0

        func emitOwnedMedia(for blockID: UUID) {
            // Match the editor: anchored photos precede tables before the remaining media.
            for img in imagesByBlock[blockID] ?? [] { fragments.append(.image(img)) }
            for table in tablesByBlock[blockID] ?? [] { fragments.append(.table(table)) }
            for (ref, idx) in collectionsByBlock[blockID] ?? [] { fragments.append(.collection(ref, index: idx)) }
            // Match DocsMediaFlowOrder: timestamp first, then raw object UUID for equal timestamps.
            var media = [(Date, UUID, Fragment)]()
            for file in filesByBlock[blockID] ?? [] { media.append((file.addedAt, file.id, .file(file))) }
            for sketch in sketchesByBlock[blockID] ?? [] { media.append((sketch.createdAt, sketch.id, .sketch(sketch))) }
            for card in linksByBlock[blockID] ?? [] { media.append((card.addedAt, card.id, .linkCard(card))) }
            media.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
            fragments.append(contentsOf: media.map { $0.2 })
        }

        func emitBlockContent(_ block: TextBlock, text: String, depth: Int) {
            if let content = block.content {
                switch content {
                case .pageBreak:
                    hardBreaks += 1
                    if !text.isEmpty {
                        fragments.append(.line(text: text, blockID: block.id, isDone: text.hasPrefix("☑ "), depth: depth))
                    }
                    fragments.append(.pageBreak(blockID: block.id))
                case .code(let lang, let source):
                    let resolved = DocsCodeLanguage.resolved(id: block.codeLanguageID, fallback: lang)
                    fragments.append(.codeBlock(language: resolved.displayName, source: source))
                case .equation(let source):
                    fragments.append(.equationBlock(source: source))
                case .whiteboard(let targetID):
                    fragments.append(.whiteboardBadge(title: text.isEmpty ? "Whiteboard" : text, targetID: targetID))
                }
            } else {
                fragments.append(.line(text: text, blockID: block.id, isDone: text.hasPrefix("☑ "), depth: depth))
            }
        }

        func emitScope(
            start: Int,
            end: Int,
            parentTarget: Target?,
            parentTitle: String?,
            includeOrphans: Bool
        ) {
            var childPages = [(row: Int, title: String)]()
            var i = start
            while i < end {
                let block = blocks[i]
                let text = lineText(i)
                if block.kind == .page {
                    guard includeSubpages else {
                        i = index.end(of: i)
                        continue
                    }
                    let pageTitle = text.isEmpty ? "Untitled Page" : text
                    fragments.append(.pageCard(pageID: block.id, title: pageTitle, depth: block.depth))
                    if !visitedPages.contains(block.id) {
                        childPages.append((row: i, title: pageTitle))
                    }
                    i = index.end(of: i)
                    continue
                }
                emitBlockContent(block, text: text, depth: block.depth)
                emitOwnedMedia(for: block.id)
                i += 1
            }

            if includeOrphans {
                for table in orphanTables { fragments.append(.table(table)) }
                for img in orphanImages { fragments.append(.image(img)) }
                for (ref, idx) in orphanCollections { fragments.append(.collection(ref, index: idx)) }
                for file in orphanFiles { fragments.append(.file(file)) }
                for sketch in orphanSketches { fragments.append(.sketch(sketch)) }
                for card in orphanLinks { fragments.append(.linkCard(card)) }
            }

            for child in childPages {
                let pageBlock = blocks[child.row]
                guard visitedPages.insert(pageBlock.id).inserted else { continue }
                includedPages.append(pageBlock.id)
                fragments.append(.pageSectionHeader(
                    pageID: pageBlock.id,
                    title: child.title,
                    parentTarget: parentTarget,
                    parentTitle: parentTitle,
                    depth: pageBlock.depth,
                    forcesNewPage: newPagePerSubpage
                ))
                emitOwnedMedia(for: pageBlock.id)
                emitScope(
                    start: child.row + 1,
                    end: index.end(of: child.row),
                    parentTarget: .page(pageBlock.id),
                    parentTitle: child.title,
                    includeOrphans: false
                )
            }
        }

        if let activeRow {
            // Active page: emit its direct media first; suppress ancestor `parentTarget` completely (no leak!).
            emitOwnedMedia(for: blocks[activeRow].id)
            emitScope(
                start: rootStart,
                end: rootEnd,
                parentTarget: .page(blocks[activeRow].id),
                parentTitle: title.isEmpty ? "Untitled Page" : title,
                includeOrphans: false
            )
        } else {
            emitScope(
                start: rootStart,
                end: rootEnd,
                parentTarget: .root,
                parentTitle: title.isEmpty ? "Document" : title,
                includeOrphans: scope == .wholeDocument
            )
        }

        let totalPages = blocks.filter { $0.kind == .page }.count
        let excludedPages = max(0, totalPages - includedPages.count - (activeRow != nil ? 1 : 0))
        return DocsExportPlan(
            fragments: fragments,
            summary: Summary(
                allowedBlockIDs: allowed,
                includedPageIDs: includedPages,
                hasNestedPages: !includedPages.isEmpty,
                hardBreakCount: hardBreaks,
                excludedPageCount: excludedPages
            )
        )
    }
}
