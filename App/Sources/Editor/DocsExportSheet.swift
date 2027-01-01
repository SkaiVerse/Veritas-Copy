import SwiftUI
import UIKit
import PDFKit
import PencilKit
import DocumentModel

/// Adaptive PDF preview and background rules, independent of the rendered artifact bytes.
enum DocsPDFPreviewLayout {
    static func usesTwoPageSpread(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= 620 && size.height >= 360
    }

    static func initialPageColors(document: VeritasDocument) -> Bool {
        guard let style = document.textPageStyle else { return false }
        return style.documentColorHex != nil || style.textColorHex != nil || DocsPageLayout.hasBackdrop(style)
    }

    static func usesBackdrop(document: VeritasDocument?, options: DocsExportOptions) -> Bool {
        guard options.usePageColors, !options.useDarkAppearance, let style = document?.textPageStyle else { return false }
        return DocsPageLayout.hasBackdrop(style)
    }
}

/// Pure UIKit renderer producing real preview & share payloads for `DocsExportSheet`.
/// Never writes to disk until the user explicitly taps Export or Share (Cancel is inert).
@MainActor
enum DocsExportRenderer {
    struct ImageRenderResult {
        let image: UIImage
        let wasTruncated: Bool
    }

    /// Measure and draw the same TextKit fragments, even for long, mixed-script captions.
    static func visitLines(_ attrString: NSAttributedString, width: CGFloat, font: UIFont,
                           visit: (NSAttributedString, CGFloat) -> Void) {
        let storage = NSTextStorage(attributedString: attrString)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)

        var glyphIndex = 0
        let totalGlyphs = layout.numberOfGlyphs
        if totalGlyphs == 0 {
            visit(attrString, font.lineHeight * 0.7)
            return
        }
        while glyphIndex < totalGlyphs {
            var lineRange = NSRange()
            let frag = layout.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
            let chars = layout.characterRange(forGlyphRange: lineRange, actualGlyphRange: nil)
            visit(attrString.attributedSubstring(from: chars), max(font.lineHeight + 2, ceil(frag.height)))
            glyphIndex = NSMaxRange(lineRange)
        }
    }

    static func photoCaptions(_ captions: [String?], width: CGFloat, font: UIFont) -> (labels: [String], height: CGFloat) {
        let labels = captions.indices.compactMap { i -> String? in
            guard let caption = captions[i], !caption.isEmpty else { return nil }
            let prefix = captions.count == 3 ? ["Left: ", "Center: ", "Right: "][i] :
                (captions.count == 2 ? (i == 0 ? "Left: " : "Right: ") : "")
            return prefix + caption
        }
        var height: CGFloat = 0
        for label in labels {
            let value = NSAttributedString(string: label, attributes: [.font: font])
            visitLines(value, width: width, font: font) { _, pitch in height += pitch }
            height += 4
        }
        return (labels, height)
    }

    /// Flatten only the visible crop. Clipping a full photo in the PDF context
    /// alone would still embed the off-page pixels.
    static func coverStrip(_ image: UIImage, position: Double) -> UIImage {
        let width = min(1600, max(1, image.size.width * image.scale))
        let size = CGSize(width: width, height: max(1, (width / DocsPageLayout.coverAspect).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let bounds = CGRect(origin: .zero, size: size)
            image.draw(in: DocsPageLayout.crop(image.size, in: bounds, position: position))
        }
    }

    static func printColors(_ document: VeritasDocument?, options: DocsExportOptions) -> (paper: UIColor, ink: UIColor) {
        if options.useDarkAppearance {
            return (UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1),
                    UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))
        }
        if options.usePageColors, let document, let style = document.textPageStyle {
            let paper = DocsPageLayout.effectivePaperUIColor(paper: document.paperColor, style: style)
            let ink = DocsPageLayout.effectiveTextUIColor(paper: document.paperColor, style: style)
            return (paper, ink)
        }
        return (.white, UIColor(white: 0.08, alpha: 1))
    }

    static func renderPDF(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        assetDirectory: URL,
        collectionSummaries: [String] = [],
        activePageID: UUID? = nil,
        fullBody: String? = nil,
        payload: DocsExportPayload? = nil,
        onIncompleteRender: @escaping () -> Void = {}
    ) -> Data {
        let scoped = payload?.fragments ?? DocsExportPlan.build(
            document: document,
            title: title,
            body: (options.scope == .activePage && activePageID != nil) ? (fullBody ?? body) : body,
            scope: options.scope,
            activePageID: activePageID,
            selectedText: options.scope == .selection ? body : nil,
            selectedBlockLines: nil,
            newPagePerSubpage: options.newPagePerSubpage,
            includeCollectionPreviews: options.includeCollectionPreviews
        ).fragments
        let fragments = DocsExportPayload.printFragments(scoped)
        let size = options.pageSizePoints
        let pageBounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        // Portrait Letter matches the editor column and paper, independent of zoom.
        let margin = TextDocPageMetrics.sideMargin
        let verticalMargin = DocsSheetGeometry(width: TextDocPageMetrics.textWidth).margin
        let page = DocsSheetGeometry(printHeight: pageBounds.height, margin: verticalMargin)
        let contentWidth = pageBounds.width - margin * 2
        let palette = printColors(document, options: options)
        let bgColor = palette.paper
        let fgColor = palette.ink
        let dark = DocsPageLayout.isDarkColor(bgColor)
        func legible(_ candidate: UIColor) -> UIColor {
            DocsPageLayout.contrastRatio(candidate, bgColor) >= 4.5 ? candidate : fgColor
        }
        let mutedColor = legible(UIColor(white: dark ? 0.70 : 0.40, alpha: 1))
        let accentColor = legible(dark ? UIColor(red: 0.49, green: 0.73, blue: 1.0, alpha: 1)
                                       : UIColor(red: 0.08, green: 0.36, blue: 0.76, alpha: 1))
        let gridStroke = UIColor(white: dark ? 0.43 : 0.68, alpha: 1)
        let headerFill = fgColor.withAlphaComponent(0.08)
        let cardFill = fgColor.withAlphaComponent(0.05)

        struct Anchor { let pageIndex: Int; let point: CGPoint }
        struct InternalLink {
            let sourcePage: Int
            let rect: CGRect
            let target: DocsExportPlan.Target
            let isReturn: Bool
            var fallback: DocsExportPlan.Target? = nil
        }
        struct ExternalLink { let sourcePage: Int; let rect: CGRect; let url: URL }

        var destinations: [DocsExportPlan.Target: Anchor] = [:]
        var returnTargets: [DocsExportPlan.Target: Anchor] = [:]
        var internalLinks: [InternalLink] = []
        var externalLinks: [ExternalLink] = []

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let rawPDF = renderer.pdfData { ctx in
            var pageNumber = 0
            var cursorY: CGFloat = verticalMargin
            var atFreshPage = true

            func beginNewPage() {
                ctx.beginPage()
                pageNumber += 1
                bgColor.setFill()
                ctx.cgContext.fill(pageBounds)
                cursorY = verticalMargin
                atFreshPage = true
            }

            func currentPageIndex() -> Int { max(0, pageNumber - 1) }

            func drawFooter() {
                guard options.showPageNumbers else { return }
                let label = "\(pageNumber)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                    .foregroundColor: mutedColor
                ]
                let sz = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(x: (pageBounds.width - sz.width) * 0.5, y: pageBounds.height - verticalMargin * 0.62),
                    withAttributes: attrs
                )
            }

            func ensureSpace(_ height: CGFloat) {
                if !atFreshPage && page.requiresNextPage(offset: cursorY - verticalMargin, height: height) {
                    drawFooter()
                    beginNewPage()
                }
            }

            /// Splits any paragraph taller than one page cleanly across page breaks (8O.1 / G3).
            @MainActor
            func drawPaginatedText(_ text: String, font: UIFont, color: UIColor, strikethrough: Bool = false, indent: CGFloat = 0, blockID: UUID? = nil) {
                let drawW = max(120, contentWidth - indent)
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                if strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                let attrString = NSMutableAttributedString(string: text.isEmpty ? " " : text, attributes: attrs)
                payload?.source.emphasis(for: blockID, text: text, onto: attrString, base: font, selectionOnly: options.scope == .selection)
                visitLines(attrString, width: drawW, font: font) { lineText, lineH in
                    ensureSpace(lineH)
                    // Draw pre-laid-out lines at a point so descenders are never clipped.
                    lineText.draw(at: CGPoint(x: margin + indent, y: cursorY))
                    cursorY += lineH
                    atFreshPage = false
                }
            }

            // Lay out one row at a time. Split at line boundaries, including
            // inside a single cell taller than a page. Keep wide columns legible.
            @MainActor
            func drawTableGrid(_ table: VeritasTableObject) {
                let padding: CGFloat = 5
                let pageBottom = verticalMargin + page.content
                let band = max(1, Int(contentWidth / 72))
                for start in stride(from: 0, to: table.columns, by: band) {
                    let columns = start..<min(start + band, table.columns)
                    let width = contentWidth / CGFloat(columns.count)
                    let font = UIFont.systemFont(ofSize: 11)
                    let bold = UIFont.systemFont(ofSize: 11, weight: .semibold)
                    if table.columns > band {
                        ensureSpace(68)
                        drawPaginatedText("Columns \(start + 1)–\(columns.upperBound)", font: bold, color: mutedColor)
                    }
                    cursorY += 6

                    func wrap(_ value: String, font: UIFont) -> [String] {
                        guard !value.isEmpty else { return [] }
                        let storage = NSTextStorage(string: value, attributes: [.font: font])
                        let layout = NSLayoutManager()
                        let container = NSTextContainer(size: CGSize(width: width - 2 * padding, height: .greatestFiniteMagnitude))
                        container.lineFragmentPadding = 0
                        layout.addTextContainer(container)
                        storage.addLayoutManager(layout)
                        layout.ensureLayout(for: container)
                        var lines = [String]()
                        let text = value as NSString
                        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
                            _, _, _, range, _ in
                            let chars = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
                            lines.append(text.substring(with: chars).trimmingCharacters(in: .newlines))
                        }
                        return lines
                    }

                    let pitch = ceil(max(bold.lineHeight, font.lineHeight)) + 4
                    func paint(_ cells: [[String]], _ slice: Range<Int>, header: Bool) {
                        let height = CGFloat(slice.count) * pitch + 2 * padding
                        for (offset, lines) in cells.enumerated() {
                            let rect = CGRect(x: margin + CGFloat(offset) * width, y: cursorY, width: width, height: height)
                            if header {
                                headerFill.setFill()
                                ctx.cgContext.fill(rect)
                            }
                            gridStroke.setStroke()
                            ctx.cgContext.stroke(rect, width: 0.6)
                            for i in slice where i < lines.count {
                                let point = CGPoint(x: rect.minX + padding,
                                                    y: rect.minY + padding + CGFloat(i - slice.lowerBound) * pitch)
                                (lines[i] as NSString).draw(at: point, withAttributes: [
                                    .font: header ? bold : font, .foregroundColor: fgColor
                                ])
                            }
                        }
                        cursorY += height
                        atFreshPage = false
                    }
                    var heading = [[String]]()
                    var repeatLines = 0
                    for row in 0..<table.rows {
                        let header = row == 0 && table.hasHeaderRow
                        let cells = columns.map { wrap(table.cell(row: row, col: $0).text, font: header ? bold : font) }
                        let count = max(1, cells.map(\.count).max() ?? 0)
                        let height = CGFloat(count) * pitch + 2 * padding
                        if header && height + pitch + 2 * padding <= page.content {
                            heading = cells
                            repeatLines = count
                        }
                        var line = 0
                        while line < count {
                            let free = pageBottom - cursorY
                            let reserved = header || repeatLines == 0 ? 0 : CGFloat(repeatLines) * pitch + 2 * padding
                            let fitsFresh = height + reserved <= page.content
                            if free < pitch + 2 * padding || (line == 0 && fitsFresh && height > free) {
                                drawFooter()
                                beginNewPage()
                                if !header && repeatLines > 0 { paint(heading, 0..<repeatLines, header: true) }
                            }
                            let capacity = max(1, Int((pageBottom - cursorY - 2 * padding) / pitch))
                            let end = min(count, line + capacity)
                            paint(cells, line..<end, header: header)
                            line = end
                        }
                    }
                    cursorY += 10
                }
            }

            @MainActor
            func drawPhotos(_ photos: [VeritasImageObject]) {
                guard !photos.isEmpty else { return }
                let images = photos.map { DocsExportPayload.photo($0, directory: assetDirectory) }
                let captionFont = UIFont.italicSystemFont(ofSize: 10.5)
                let captions = photoCaptions(photos.map(\.caption), width: contentWidth, font: captionFont)
                let row = DocsPhotoRows(photos, width: contentWidth, captions: [:])
                let anchored = photos.count == 1 ? photos[0].isAnchored : row.slots.count == photos.count
                let gap = anchored ? DocsPhotoRows.sheetGap : 8
                let lane = (contentWidth - 12 * CGFloat(photos.count - 1)) / CGFloat(photos.count)
                let frames = photos.indices.map { i -> CGRect in
                    let photo = photos[i]
                    if anchored {
                        return DocsPhotoRows.frame(rect: photo.rect, large: photo.displaySize == .large,
                                                   slot: row.slots[photo.id], width: contentWidth,
                                                   limit: page.content - 2 * gap, caption: captions.height)
                    }
                    // Floating legacy photos have no column slot. Keep their previous fit.
                    let size = images[i]?.size ?? CGSize(width: lane, height: 44)
                    let scale = min(lane / max(1, size.width), 320 / max(1, size.height))
                    return CGRect(x: CGFloat(i) * (lane + 12), y: 0, width: lane, height: size.height * scale)
                }
                let height = frames.map(\.height).max() ?? 44
                ensureSpace(height + 2 * gap + captions.height)
                for i in photos.indices {
                    let rect = frames[i].offsetBy(dx: margin, dy: cursorY + gap)
                    if let image = images[i] {
                        // Keep all exported pixels and flattened markup within the saved frame.
                        let scale = min(rect.width / max(1, image.size.width), rect.height / max(1, image.size.height))
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                              width: size.width, height: size.height))
                    }
                    else {
                        onIncompleteRender()
                        ("Image unavailable" as NSString).draw(in: rect, withAttributes: [
                            .font: UIFont.italicSystemFont(ofSize: 11), .foregroundColor: mutedColor
                        ])
                    }
                }
                cursorY += height + 2 * gap
                atFreshPage = false
                for label in captions.labels {
                    drawPaginatedText(label, font: captionFont, color: mutedColor)
                    cursorY += 4
                }
            }

            @MainActor
            func drawSketch(_ sketch: DocsSketchObject) {
                if let image = DocsExportPayload.sketchImage(sketch, directory: assetDirectory) {
                let drawH: CGFloat = 150
                    ensureSpace(drawH + 28)
                    let rect = CGRect(x: margin, y: cursorY + 6, width: min(contentWidth, 360), height: drawH)
                    cardFill.setFill()
                    UIBezierPath(roundedRect: rect, cornerRadius: 8).fill()
                    gridStroke.setStroke()
                    let border = UIBezierPath(roundedRect: rect, cornerRadius: 8)
                    border.lineWidth = 0.7
                    border.stroke()
                    let scale = DocsSketchPage.scale(for: image.size, in: rect.size, inset: 6)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                      width: size.width, height: size.height))
                cursorY += drawH + 12
                    drawPaginatedText("Sketch: \(sketch.title)", font: UIFont.italicSystemFont(ofSize: 10), color: mutedColor)
                    cursorY += 4
                } else {
                    onIncompleteRender()
                    ensureSpace(32)
                    let card = CGRect(x: margin, y: cursorY + 4, width: contentWidth, height: 28)
                    cardFill.setFill()
                    UIBezierPath(roundedRect: card, cornerRadius: 6).fill()
                    ("Sketch: \(sketch.title) (preview unavailable)" as NSString).draw(
                        in: card.insetBy(dx: 10, dy: 7),
                        withAttributes: [.font: UIFont.italicSystemFont(ofSize: 10.5), .foregroundColor: mutedColor]
                    )
                    cursorY += 36
                    atFreshPage = false
                }
            }

            func drawBadge(label: String, subtitle: String?, url: URL? = nil) {
                let h: CGFloat = subtitle == nil ? 30 : 42
                ensureSpace(h + 8)
                let rect = CGRect(x: margin, y: cursorY + 4, width: contentWidth, height: h)
                cardFill.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 7).fill()
                gridStroke.setStroke()
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 7)
                path.lineWidth = 0.6
                path.stroke()
                (label as NSString).draw(
                    in: CGRect(x: rect.minX + 10, y: rect.minY + 7, width: rect.width - 20, height: 18),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: url != nil ? accentColor : fgColor]
                )
                if let subtitle, !subtitle.isEmpty {
                    (subtitle as NSString).draw(
                        in: CGRect(x: rect.minX + 10, y: rect.minY + 23, width: rect.width - 20, height: 15),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 9.5), .foregroundColor: mutedColor]
                    )
                }
                if let url {
                    externalLinks.append(ExternalLink(sourcePage: currentPageIndex(), rect: rect, url: url))
                }
                cursorY += h + 8
                atFreshPage = false
            }

            beginNewPage()
            destinations[.root] = Anchor(pageIndex: 0, point: CGPoint(x: margin, y: cursorY))
            if let activePageID, options.scope == .activePage {
                destinations[.page(activePageID)] = Anchor(pageIndex: 0, point: CGPoint(x: margin, y: cursorY))
            }

            if options.showCover, options.scope == .wholeDocument,
               let coverName = document.textPageStyle?.coverFilename {
                if let coverURL = DocsExportPayload.localAsset(coverName, directory: assetDirectory),
                   (try? DocsExportFiles.fingerprint(coverURL)) != nil,
                   let cover = PDFAndExportManager.downsampledImage(at: coverURL, maxPixelEdge: 1600) {
                    let coverRect = CGRect(x: margin, y: cursorY, width: contentWidth,
                                           height: contentWidth / DocsPageLayout.coverAspect)
                    ctx.cgContext.saveGState()
                    UIBezierPath(roundedRect: coverRect, cornerRadius: 10).addClip()
                    coverStrip(cover, position: document.textPageStyle?.coverPosition ?? 0.5).draw(in: coverRect)
                    ctx.cgContext.restoreGState()
                    cursorY += coverRect.height + DocsSheetHeader.coverGap
                    atFreshPage = false
                } else {
                    onIncompleteRender()
                }
            }

            if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let titleSize = options.format == .image
                    ? CGFloat(options.fontSize.titlePointSize) : DocsSheetHeader.titlePointSize
                drawPaginatedText(title, font: UIFont.systemFont(ofSize: titleSize, weight: .bold), color: fgColor)
                cursorY += DocsSheetHeader.titleGap
            }

            let bodyFont = UIFont.systemFont(ofSize: options.format == .image ? CGFloat(options.fontSize.bodyPointSize) : 12.5)
            var pendingBreak = false
            var nextFragment = 0
            for (position, fragment) in fragments.enumerated() {
                if position < nextFragment { continue }
                if case .pageBreak = fragment {
                    pendingBreak = !atFreshPage
                    continue
                }
                if pendingBreak {
                    drawFooter()
                    beginNewPage()
                    pendingBreak = false
                }
                switch fragment {
                case .line(let text, let blockID, let isDone, let depth):
                    let indent = CGFloat(min(depth, 4)) * 14
                    drawPaginatedText(text, font: bodyFont, color: isDone ? mutedColor : fgColor, strikethrough: isDone, indent: indent, blockID: blockID)
                case .pageBreak: break // Deferred until the next printable fragment.
                case .pageCard(let pageID, let pageTitle, let depth):
                    let indent = CGFloat(min(depth, 3)) * 12
                    ensureSpace(38)
                    let rect = CGRect(x: margin + indent, y: cursorY + 4, width: max(120, contentWidth - indent), height: 30)
                    cardFill.setFill()
                    UIBezierPath(roundedRect: rect, cornerRadius: 7).fill()
                    gridStroke.setStroke()
                    let border = UIBezierPath(roundedRect: rect, cornerRadius: 7)
                    border.lineWidth = 0.7
                    border.stroke()
                    ("▸ \(pageTitle)" as NSString).draw(
                        in: rect.insetBy(dx: 10, dy: 7),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: accentColor]
                    )
                    let target = DocsExportPlan.Target.page(pageID)
                    internalLinks.append(InternalLink(sourcePage: currentPageIndex(), rect: rect, target: target, isReturn: false))
                    returnTargets[target] = Anchor(pageIndex: currentPageIndex(), point: CGPoint(x: rect.minX, y: rect.minY))
                    cursorY += 38
                    atFreshPage = false
                case .pageSectionHeader(let pageID, let pageTitle, let parentTarget, let parentTitle, let depth, let forcesNewPage):
                    if forcesNewPage && !atFreshPage {
                        drawFooter()
                        beginNewPage()
                    } else {
                        cursorY += 12
                        // Keep back-link + section heading + first line together (10 Nested export.md).
                        ensureSpace(64)
                    }
                    let target = DocsExportPlan.Target.page(pageID)
                    destinations[target] = Anchor(pageIndex: currentPageIndex(), point: CGPoint(x: margin, y: cursorY))
                    if let parentTarget {
                        let backText = "← Back to \(parentTitle ?? "Parent")" as NSString
                        let backAttrs: [NSAttributedString.Key: Any] = [
                            .font: UIFont.systemFont(ofSize: 10.5, weight: .medium),
                            .foregroundColor: accentColor
                        ]
                        let sz = backText.size(withAttributes: backAttrs)
                        let backRect = CGRect(x: margin, y: cursorY, width: min(contentWidth, sz.width + 8), height: 18)
                        backText.draw(in: backRect, withAttributes: backAttrs)
                        internalLinks.append(InternalLink(
                            sourcePage: currentPageIndex(),
                            rect: backRect,
                            target: target,
                            isReturn: true,
                            fallback: parentTarget
                        ))
                        cursorY += 20
                        atFreshPage = false
                    }
                    let headerFont = UIFont.systemFont(ofSize: depth == 0 ? 18 : 15.5, weight: depth == 0 ? .bold : .semibold)
                    drawPaginatedText(pageTitle, font: headerFont, color: fgColor)
                    cursorY += 6
                case .table(let table):
                    drawTableGrid(table)
                case .image:
                    let row = DocsExportPayload.photoRow(at: position, in: fragments)
                    drawPhotos(row)
                    nextFragment = position + row.count
                case .file(let file):
                    let kb = max(1, Int((Double(file.byteCount) / 1024.0).rounded()))
                    drawBadge(label: "Attachment: \(file.displayName)",
                              subtitle: "\(file.fileExtension.uppercased()) · \(kb) KB · Original stays in Veritas")
                case .sketch(let sketch):
                    drawSketch(sketch)
                case .linkCard(let card):
                    let url = card.validURL
                    drawBadge(label: card.title.isEmpty ? card.urlString : card.title,
                              subtitle: card.urlString, url: url)
                case .collection(let ref, let idx):
                    guard options.includeCollectionPreviews else { continue }
                    let preview = payload?.previews[ref.id]?.text ??
                        (collectionSummaries.indices.contains(idx) ? collectionSummaries[idx] : DocsExportRows.unavailable)
                    drawPaginatedText(preview, font: UIFont.monospacedSystemFont(ofSize: 10, weight: .regular), color: fgColor)
                    cursorY += 4
                case .codeBlock(let language, let source):
                    cursorY += 4
                    drawPaginatedText("[\(language)]\n\(source)", font: UIFont.monospacedSystemFont(ofSize: 10.5, weight: .regular), color: fgColor)
                    cursorY += 6
                case .equationBlock(let source):
                    cursorY += 4
                    drawPaginatedText("Equation: \(source)", font: UIFont.italicSystemFont(ofSize: 11.5), color: fgColor)
                    cursorY += 6
                case .whiteboardBadge(let badgeTitle, _):
                    drawBadge(label: "Whiteboard: \(badgeTitle)", subtitle: "Linked board reference — open in Veritas to edit")
                }
            }

            drawFooter()
        }

        // Pass 2: Attach exact PDFKit XYZ internal links and safe-scheme external URI links.
        guard !internalLinks.isEmpty || !externalLinks.isEmpty else { return rawPDF }
        guard let pdfDoc = PDFDocument(data: rawPDF) else {
            onIncompleteRender()
            return rawPDF
        }
        let border = PDFBorder()
        border.lineWidth = 0
        for link in internalLinks {
            guard let sourcePage = pdfDoc.page(at: link.sourcePage) else { onIncompleteRender(); continue }
            let resolvedAnchor: Anchor? = link.isReturn
                ? (returnTargets[link.target] ?? link.fallback.flatMap { destinations[$0] })
                : destinations[link.target]
            guard let anchor = resolvedAnchor,
                  let destPage = pdfDoc.page(at: anchor.pageIndex) else { onIncompleteRender(); continue }
            let srcH = sourcePage.bounds(for: .mediaBox).height
            let dstH = destPage.bounds(for: .mediaBox).height
            let pdfRect = CGRect(x: link.rect.minX, y: srcH - link.rect.maxY, width: link.rect.width, height: link.rect.height)
            let pdfPoint = CGPoint(x: anchor.point.x, y: max(0, min(dstH, dstH - anchor.point.y)))
            let ann = PDFAnnotation(bounds: pdfRect, forType: .link, withProperties: nil)
            ann.border = border
            ann.action = PDFActionGoTo(destination: PDFDestination(page: destPage, at: pdfPoint))
            sourcePage.addAnnotation(ann)
        }
        for ext in externalLinks {
            guard let sourcePage = pdfDoc.page(at: ext.sourcePage) else { onIncompleteRender(); continue }
            let srcH = sourcePage.bounds(for: .mediaBox).height
            let pdfRect = CGRect(x: ext.rect.minX, y: srcH - ext.rect.maxY, width: ext.rect.width, height: ext.rect.height)
            let ann = PDFAnnotation(bounds: pdfRect, forType: .link, withProperties: nil)
            ann.border = border
            ann.action = PDFActionURL(url: ext.url)
            sourcePage.addAnnotation(ann)
        }
        guard let annotated = pdfDoc.dataRepresentation() else {
            onIncompleteRender()
            return rawPDF
        }
        return annotated
    }

    static func renderImage(
        title: String,
        body: String,
        document: VeritasDocument? = nil,
        assetDirectory: URL? = nil,
        options: DocsExportOptions
    ) -> ImageRenderResult {
        let spec = options.imageCanvasSize
        let width = CGFloat(spec.width)
        let pad: CGFloat = 44
        let innerWidth = width - pad * 2
        let palette = printColors(document, options: options)
        let bgColor = palette.paper
        let fgColor = palette.ink

        let coverImage: UIImage? = {
            guard options.showCover, options.scope == .wholeDocument,
                  let dir = assetDirectory,
                  let name = document?.textPageStyle?.coverFilename else { return nil }
            let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: dir)
            return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 1200)
        }()
        let coverH: CGFloat = coverImage != nil ? innerWidth / DocsPageLayout.coverAspect + 16 : 0

        let titleAttr = NSAttributedString(
            string: options.showTitle ? title : "",
            attributes: [.font: UIFont.systemFont(ofSize: CGFloat(options.fontSize.titlePointSize), weight: .bold), .foregroundColor: fgColor]
        )
        let titleH: CGFloat = options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ceil(titleAttr.boundingRect(with: CGSize(width: innerWidth, height: 600),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 18
            : 0

        let cleanBody = body.replacingOccurrences(of: "\u{FFFC}", with: "")
        let bodyAttr = NSAttributedString(
            string: cleanBody,
            attributes: [.font: UIFont.systemFont(ofSize: CGFloat(options.fontSize.bodyPointSize)), .foregroundColor: fgColor]
        )
        let rawBodyH = ceil(bodyAttr.boundingRect(
            with: CGSize(width: innerWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).height)

        let maxH = CGFloat(DocsExportBuilder.maxSafeImageHeightPoints)
        let naturalH = pad * 2 + coverH + titleH + max(120, rawBodyH)
        let targetH: CGFloat
        let truncated: Bool
        if let fixed = spec.fixedHeight {
            targetH = CGFloat(fixed)
            truncated = naturalH > targetH + 4
        } else {
            targetH = min(maxH, max(CGFloat(spec.minHeight), naturalH))
            truncated = naturalH > maxH
        }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: targetH))
        let img = renderer.image { ctx in
            bgColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: targetH))
            var y = pad
            if let coverImage {
                let cRect = CGRect(x: pad, y: y, width: innerWidth, height: coverH - 16)
                ctx.cgContext.saveGState()
                UIBezierPath(roundedRect: cRect, cornerRadius: 12).addClip()
                coverStrip(coverImage, position: document?.textPageStyle?.coverPosition ?? 0.5).draw(in: cRect)
                ctx.cgContext.restoreGState()
                y += coverH
            }
            if titleH > 0 {
                titleAttr.draw(in: CGRect(x: pad, y: y, width: innerWidth, height: titleH))
                y += titleH
            }
            let remaining = max(0, targetH - y - pad)
            bodyAttr.draw(in: CGRect(x: pad, y: y, width: innerWidth, height: remaining))
        }
        return ImageRenderResult(image: img, wasTruncated: truncated)
    }

    static func renderRTFData(title: String, body: String, options: DocsExportOptions) -> Data {
        let full = DocsExportBuilder.buildPlainText(title: title, body: body, options: options)
        let attr = NSAttributedString(string: full, attributes: [
            .font: UIFont.systemFont(ofSize: 14)
        ])
        return (try? attr.data(from: NSRange(location: 0, length: attr.length),
                               documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? Data(full.utf8)
    }

    static func writeTemporaryFile(data: Data, filename: String) throws -> URL {
        try DocsExportFiles.stage(data, filename: filename)
    }

}

/// The source pins the owner, revision, page and selection. Generation also
/// changes when the user revokes and then restores the same consent.
struct DocsExportRequest: Equatable {
    let sourceID: UUID
    let generation: UUID
    let options: DocsExportOptions
    let includeSubpages: Bool

    @MainActor
    func review(_ source: DocsExportSource, rows: [UUID: DocsExportRows]) -> DocsExportReview? {
        guard sourceID == source.id, options.scope != .selection || !source.selection.isEmpty,
              options.scope != .activePage || source.pageID != nil else { return nil }
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: includeSubpages,
                                        previews: rows)
        let links = payload.fragments.compactMap { part -> CollectionReference? in
            if case .collection(let link, _) = part { return link }
            return nil
        }
        guard Set(links.map(\.id)).count == links.count, links.count == rows.count,
              payload.previews == rows else { return nil }
        return DocsExportReview(request: self, payload: payload, references: links)
    }
}

/// Only this projection can leave the sheet. Equality includes saved revisions,
/// displayed field order, shortened values and distinct, visible records.
@MainActor
struct DocsExportReview {
    let request: DocsExportRequest
    let payload: DocsExportPayload
    let references: [CollectionReference]
    var bundlePins: [String: DocsExportFiles.Fingerprint]?

    func accepts(_ latest: DocsExportRequest, current: [UUID: DocsExportRows]) -> Bool {
        request == latest && payload.previews == current
    }
}

/// Frozen inputs keep preview, copy, print and sharing on the same pane revision.
struct DocsExportSheet: View {
    let source: DocsExportSource
    let store: CollectionStore
    let assetDirectory: URL
    let isCurrent: () -> Bool
    let validateDelivery: () throws -> Void
    private var document: VeritasDocument { source.document }

    init(source: DocsExportSource, store: CollectionStore, assetDirectory: URL,
         validateDelivery: @escaping () throws -> Void = {}, isCurrent: @escaping () -> Bool) {
        self.validateDelivery = validateDelivery
        self.source = source
        self.store = store
        self.assetDirectory = assetDirectory
        self.isCurrent = isCurrent
        var initial = DocsExportOptions(scope: source.initialScope, format: source.initialFormat)
        initial.usePageColors = DocsPDFPreviewLayout.initialPageColors(document: source.document)
        _options = State(initialValue: initial)
        _confirmFullBackup = State(initialValue: source.reviewBackup)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var options: DocsExportOptions
    @State private var shareURL: URL?
    @State private var exportError: String?
    @State private var copiedFeedback = false
    @State private var confirmFullBackup = false
    @State private var backupID: UUID?
    private var backupDisclosure: String {
        let boards = document.docsPrivateBoards ?? []
        let files = PDFAndExportManager.referencedAssetNames(in: document).count
        let pageCount = (document.textBlocks ?? []).filter { $0.kind == .page }.count
        let collections = Set(document.collectionReferences.map(\.collectionID)).count
        return "Entire note including private content and all \(pageCount) subpages, \(files) local files and \(boards.count) private boards. Preview limits do not apply. \(collections) linked Collections, other notes and standalone boards remain references and need separate backups. Sharing does not confirm a saved copy."
    }
    @State private var includeSubpages = true
    @State private var requestID = UUID()
    @State private var review: DocsExportReview?
    @State private var artifact: DocsExportPayload.Artifact?
    @State private var delivery: Delivery?
    private enum Delivery: Equatable { case share, bundle, copy, printPDF }
    private var request: DocsExportRequest {
        DocsExportRequest(sourceID: source.id, generation: requestID, options: options, includeSubpages: includeSubpages)
    }
    private func option<Value>(_ key: WritableKeyPath<DocsExportOptions, Value>) -> Binding<Value> {
        Binding(get: { options[keyPath: key] }, set: { value in
            options[keyPath: key] = value
            resetPreviews(enabled: options.includeCollectionPreviews)
        })
    }

    private var availableScopes: [DocsExportScope] {
        var list: [DocsExportScope] = [.wholeDocument]
        if source.pageID != nil { list.append(.activePage) }
        if !source.selection.isEmpty { list.append(.selection) }
        return list
    }

    private var references: [CollectionReference] {
        source.fragments(options, includeSubpages: includeSubpages).compactMap {
            if case .collection(let link, _) = $0 { return link }
            return nil
        }
    }

    private var ready: Bool { isCurrent() && review?.request == request && delivery == nil }

    private var hasChildren: Bool {
        if options.scope == .selection { return false }
        let index = source.snapshot.index
        if options.scope == .activePage, let id = source.pageID, let i = source.rows[id] {
            return index.blocks[(i + 1)..<index.end(of: i)].contains { $0.kind == .page }
        }
        return index.blocks.contains { $0.kind == .page }
    }

    private func resetPreviews(enabled: Bool = false) {
        options.includeCollectionPreviews = enabled
        requestID = UUID()
        review = nil
        artifact = nil
        delivery = nil
        backupID = nil
        discardShare()
        confirmFullBackup = false
        exportError = nil
        copiedFeedback = false
    }

    private var warnings: [String] {
        var notes = ["Linked notes, standalone boards and record bodies are excluded from this preview."]
        let parts = review?.payload.fragments ?? []
        notes.append("Review the captured edit before sharing. Later changes require reopening Export.")
        if !options.includeCollectionPreviews && !references.isEmpty {
            notes.append("Collection records are omitted until you enable previews.")
        }
        if parts.contains(where: { if case .whiteboardBadge = $0 { return true }; return false }) {
            notes.append("Whiteboards export as labels only. Board contents stay private.")
        }
        if parts.contains(where: { if case .file = $0 { return true }; return false }) {
            notes.append("Only TextBundle includes original attached files. Check their contents before sharing.")
        }
        if options.format == .word {
            notes.append("Word keeps editable cell text, web cards and subpage links. Formulas and page destinations are reduced to cell text. Photos, markup and sketches become inline images. Covers and page colors are omitted.")
        } else if parts.contains(where: { if case .table = $0 { return true }; return false }) {
            notes.append("Wide tables print in column groups. Long rows continue on the next sheet.")
        }
        if options.format != .pdf && options.format != .image && options.format != .word &&
            parts.contains(where: { part in
                switch part { case .image, .sketch: return true; default: return false }
            }) {
            notes.append("Images and sketches use text labels here. TextBundle also includes visual assets.")
        }
        if options.format == .markdown, review != nil, review?.bundlePins == nil {
            notes.append("TextBundle needs every included file. Restore missing or changed assets and reopen Export.")
        }
        if options.scope == .selection {
            notes.append("Text selections include visible text only. Block selections also include their visible attachments.")
        }
        notes.append("Only committed edits are included. Finish any open draft first. Equations use source text. Tables flatten to cell text. Use a full backup to keep formulas, page links and editable layers.")
        if options.format == .pdf || options.format == .image {
            notes.append("Print layout reflows text and flattens drawings and markup. Long card labels can be shortened. Use text output to read them in full.")
        }
        if options.format == .image {
            notes.append("Fixed ratios show the first page only. Fit Document stops at 10,000 pixels. Use PDF for all pages.")
        }
        if case .image(_, _, true)? = artifact {
            notes.append("This PNG omits content. Select PDF for complete output.")
        }
        return notes
    }

    var body: some View {
        let frozen = request
        return NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 680
                if wide {
                    HStack(spacing: 0) {
                        previewPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        controlsPane
                            .frame(width: 318)
                            .frame(maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        previewPane
                            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 300)
                        Divider()
                        controlsPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .disabled(backupID != nil || delivery != nil)
            .overlay {
                if backupID != nil {
                    VStack {
                        ProgressView("Checking full note…")
                        Button("Cancel Backup", role: .cancel) { backupID = nil }
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .onChange(of: options) { _, _ in copiedFeedback = false }
            .navigationTitle("Export \(options.format.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { resetPreviews(); dismiss() }
                }
            }
            .confirmationDialog(
                "Export Full Document Backup?",
                isPresented: $confirmFullBackup,
                titleVisibility: .visible
            ) {
                Button("Export Full Note (.veritas)") {
                    guard isCurrent() else { return }
                    backupID = UUID()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(backupDisclosure)
            }
            .task(id: backupID) { await prepareBackup() }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { discardShare() } }
            )) {
                if let shareURL {
                    DocsActivityShareSheet(items: [shareURL])
                }
            }
            .task(id: frozen) { await preparePreview(frozen) }
            .task(id: delivery) { await deliver() }
            .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
                guard options.includeCollectionPreviews, let id = event.object as? UUID,
                      references.contains(where: { $0.collectionID == id }) else { return }
                resetPreviews()
                exportError = "A Collection changed. Enable previews again to review the latest saved view."
            }
        }
    }

    private func prepareBackup() async {
        guard let ticket = backupID, !Task.isCancelled else { return }
        defer { if backupID == ticket { backupID = nil } }
        guard isCurrent() else { return }
        do {
            let note = try source.fullBackupDocument()
            let url = try await DocsExportArchive.prepare(note, directory: assetDirectory)
            guard !Task.isCancelled, backupID == ticket, isCurrent() else {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                return
            }
            do {
                try validateDelivery()
            } catch {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                throw error
            }
            exportError = nil
            shareURL = url
        } catch {
            if !Task.isCancelled, backupID == ticket, isCurrent() {
                exportError = error.localizedDescription
            }
        }
    }

    private func preparePreview(_ frozen: DocsExportRequest) async {
        guard frozen == request, isCurrent() else { return }
        do {
            var rows = [UUID: DocsExportRows]()
            if frozen.options.includeCollectionPreviews {
                rows = try await DocsExportRows.load(references, store: store)
            }
            guard !Task.isCancelled, frozen == request, isCurrent() else { return }
            guard var accepted = frozen.review(source, rows: rows) else {
                exportError = DocsExportRows.unavailable
                return
            }
            if frozen.options.format == .markdown {
                let parts = accepted.payload.fragments, directory = assetDirectory
                accepted.bundlePins = try? await Task.detached(priority: .utility) {
                    try DocsExportFiles.bundleFingerprints(parts, directory: directory)
                }.value
                guard !Task.isCancelled, frozen == request, isCurrent() else { return }
            }
            let rendered: DocsExportPayload.Artifact
            if frozen.options.format == .word {
                var writer = try accepted.payload.wordDocument(directory: assetDirectory)
                rendered = .word(try await writer.preparePreview())
            } else {
                rendered = try accepted.payload.render(directory: assetDirectory)
            }
            guard !Task.isCancelled, frozen == request, isCurrent() else { return }
            artifact = rendered
            review = accepted
        } catch {
            if !Task.isCancelled, frozen == request, isCurrent() { exportError = error.localizedDescription }
        }
    }

    private func deliver() async {
        guard let action = delivery, !Task.isCancelled else { return }
        defer { if !Task.isCancelled && delivery == action { delivery = nil } }
        guard let accepted = review, let artifact, accepted.request == request, isCurrent() else { return }
        do {
            var current = [UUID: DocsExportRows]()
            if !accepted.references.isEmpty {
                current = try await DocsExportRows.load(accepted.references, store: store)
            }
            guard !Task.isCancelled, delivery == action, isCurrent() else { return }
            guard accepted.accepts(request, current: current) else {
                resetPreviews()
                exportError = "The saved view changed. Enable previews again to review it."
                return
            }
            try validateDelivery()
            switch action {
            case .share: try performExport(accepted.payload, artifact: artifact)
            case .bundle:
                guard let pins = accepted.bundlePins else { throw DocsExportAssetError.unavailable }
                shareURL = try accepted.payload.writeBundle(directory: assetDirectory, reviewed: pins)
            case .copy:
                guard case .text(let text) = artifact else { return }
                UIPasteboard.general.string = text
                copiedFeedback = true
            case .printPDF:
                guard case .pdf(let data) = artifact else { return }
                printCurrentPDF(accepted.payload, data: data)
            }
            exportError = nil
        } catch {
            if !Task.isCancelled, accepted.request == request, isCurrent() {
                exportError = error.localizedDescription
            }
        }
    }

    // MARK: - Preview Pane

    private var previewPane: some View {
        GeometryReader { proxy in
            Group {
                if !isCurrent() {
                    Text("The note or pane changed. Close Export and reopen it from the intended page.")
                } else if let review, review.request == request, let artifact {
                    switch artifact {
                    case .pdf(let data):
                        let spread = DocsPDFPreviewLayout.usesTwoPageSpread(proxy.size)
                        ZStack {
                            previewPDFBackground
                            DocsPDFPreviewRepresentable(data: data, spread: spread)
                                .id(review.request.generation)
                                .padding(16)
                        }
                        .clipped()
                    case .image(_, let image, let cropped):
                        ScrollView {
                            VStack(spacing: 10) {
                                if cropped {
                                    Label("Image cropped. Choose PDF to include every page.",
                                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                                }
                                Image(uiImage: image).resizable().scaledToFit().shadow(radius: 6)
                            }.padding(20)
                        }
                    case .word(let output): wordPreview(output)
                    case .text(let text): textPreview(text)
                    case .rich(_, let rich):
                        ScrollView { Text(AttributedString(rich)).textSelection(.enabled).padding() }
                    }
                } else if let exportError {
                    Text(exportError).padding()
                } else {
                    ProgressView("Preparing preview…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(uiColor: .secondarySystemBackground))
    }

    @ViewBuilder private var previewPDFBackground: some View {
        let palette = DocsExportRenderer.printColors(document, options: options)
        if DocsPDFPreviewLayout.usesBackdrop(document: document, options: options),
           let style = document.textPageStyle {
            DocsBackdropView(style: style, paperColor: Color(uiColor: palette.paper),
                             directory: assetDirectory, extendsUnderSafeArea: false)
        } else if options.usePageColors || options.useDarkAppearance {
            Color(uiColor: palette.paper)
        } else {
            Color(uiColor: .secondarySystemBackground)
        }
    }

    private func wordPreview(_ output: DocsWordDocument.Output) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Word content preview").font(.headline)
                Text("Text and images read back from this file. Images appear below the text here. Open the exported file in Word or Pages to check pagination and links.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(verbatim: output.preview).textSelection(.enabled)
                ForEach(output.pictures.indices, id: \.self) { index in
                    if let image = UIImage(data: output.pictures[index]) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Figure \(index + 1)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
    }

    private func textPreview(_ text: String) -> some View {
        ScrollView {
            Text(text.isEmpty ? "(Empty)" : text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
    }

    // MARK: - Controls Pane

    private var controlsPane: some View {
        Form {
            Section("Scope") {
                Text(source.pageID == nil ? "From main Doc" : "From page: " + source.title(.activePage))
                    .font(.caption)
                Picker("Export Scope", selection: Binding(get: { options.scope }, set: { scope in
                    options.scope = scope
                    includeSubpages = true
                    resetPreviews()
                })) {
                    ForEach(availableScopes, id: \.rawValue) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                if hasChildren {
                    Toggle("Include Subpages", isOn: Binding(get: { includeSubpages }, set: { value in
                        includeSubpages = value
                        resetPreviews()
                    }))
                    if !includeSubpages && options.scope == .wholeDocument {
                        Text("Root page and valid root-owned unassigned media only. Subpage content stays out.").font(.caption)
                    }
                }
            }

            Section("Format") {
                Picker("Format", selection: option(\.format)) {
                    ForEach(DocsExportFormat.allCases, id: \.rawValue) { fmt in
                        Label(fmt.label, systemImage: fmt.systemImage).tag(fmt)
                    }
                }
            }

            Section("Options") {
                Toggle("Show Title", isOn: option(\.showTitle))
                if options.scope == .wholeDocument && document.textPageStyle?.coverFilename != nil &&
                    (options.format == .pdf || options.format == .image) {
                    Toggle("Show Cover", isOn: option(\.showCover))
                }
                if options.format == .pdf || options.format == .image || options.format == .word {
                    Picker("Paper Size", selection: option(\.paperSize)) {
                        ForEach(DocsExportPaperSize.allCases, id: \.rawValue) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                    Picker("Orientation", selection: option(\.orientation)) {
                        ForEach(DocsExportOrientation.allCases, id: \.rawValue) { o in
                            Text(o.label).tag(o)
                        }
                    }
                    Toggle("Show Page Numbers", isOn: option(\.showPageNumbers))
                    if hasChildren && includeSubpages {
                        Toggle("New page for each subpage", isOn: option(\.newPagePerSubpage))
                    }
                }
                if options.format == .image {
                    Picker("Aspect Ratio", selection: option(\.imageAspect)) {
                        ForEach(DocsExportImageAspect.allCases, id: \.rawValue) { aspect in
                            Text(aspect.label).tag(aspect)
                        }
                    }
                    Picker("Font Size", selection: option(\.fontSize)) {
                        ForEach(DocsExportFontSize.allCases, id: \.rawValue) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                }
                if options.format == .markdown {
                    Toggle("Properties as Frontmatter", isOn: option(\.includeFrontmatter))
                }
                if (options.format == .pdf || options.format == .image), document.textPageStyle != nil {
                    Toggle("Use Page Colors", isOn: option(\.usePageColors))
                        .disabled(options.useDarkAppearance)
                    if options.useDarkAppearance {
                        Text("Dark Appearance overrides page colors.").font(.caption)
                    } else if options.usePageColors {
                        let colors = DocsExportRenderer.printColors(document, options: options)
                        if DocsPageLayout.contrastRatio(colors.paper, colors.ink) < 4.5 {
                            Text("Low text contrast. Turn off Use Page Colors for dark text on white.")
                                .font(.caption)
                        }
                    }
                }
                if options.format == .pdf || options.format == .image || options.format == .html {
                    Toggle("Dark Appearance", isOn: option(\.useDarkAppearance))
                }
                if !references.isEmpty {
                    Toggle("Include Collection Previews", isOn: Binding(
                        get: { options.includeCollectionPreviews },
                        set: { resetPreviews(enabled: $0) }))
                    Text("Saved filters and visible fields only. Up to 20 records, 8 fields, and 160 characters per value per view. Live search is ignored. Record bodies stay private.")
                        .font(.caption)
                    if options.includeCollectionPreviews {
                        Button("Refresh Saved Views") { resetPreviews(enabled: true) }
                    }
                }
            }

            if !warnings.isEmpty {
                Section("Disclosure") {
                    ForEach(warnings, id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    delivery = .share
                } label: {
                    Label("Export \(options.format.label)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!ready)

                if options.format == .markdown || options.format == .html || options.format == .plainText {
                    Button {
                        delivery = .copy
                    } label: {
                        Label(copiedFeedback ? "Copied!" : "Copy Output", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!ready)
                }

                if options.format == .markdown {
                    Button {
                        delivery = .bundle
                    } label: {
                        Label("Export TextBundle (.textbundle)", systemImage: "shippingbox")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!ready || review?.bundlePins == nil)
                }

                if options.format == .pdf {
                    Button {
                        delivery = .printPDF
                    } label: {
                        Label("Print", systemImage: "printer")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!ready)
                }

                Button("Export Full Note Backup (.veritas)", systemImage: "archivebox") {
                    confirmFullBackup = true
                }
                .disabled(!isCurrent())
            }

            if let exportError {
                Section {
                    Button("Retry Preview") { resetPreviews(enabled: options.includeCollectionPreviews) }
                    Text(exportError).foregroundStyle(.red).font(.caption)
                }
            }
        }
    }

    private func discardShare() {
        guard let url = shareURL else { return }
        shareURL = nil
        let container = url.deletingLastPathComponent()
        if UUID(uuidString: container.lastPathComponent) != nil,
           container.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.temporaryDirectory.standardizedFileURL.path {
            try? FileManager.default.removeItem(at: container)
        }
    }

    private func performExport(_ output: DocsExportPayload, artifact: DocsExportPayload.Artifact) throws {
        let filename = DocsExportBuilder.sanitizedFilename(title: output.title, format: output.options.format)
        shareURL = try DocsExportRenderer.writeTemporaryFile(data: artifact.bytes, filename: filename)
    }

    private func printCurrentPDF(_ payload: DocsExportPayload, data: Data) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = payload.title
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true, completionHandler: nil)
    }
}

private struct DocsPDFPreviewRepresentable: UIViewRepresentable {
    let data: Data
    let spread: Bool

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        view.document = PDFDocument(data: data)
        applyDisplayMode(to: view)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        // The generation identity recreates the view only for a new artifact.
        applyDisplayMode(to: uiView)
    }

    private func applyDisplayMode(to view: PDFView) {
        let mode: PDFDisplayMode = spread ? .twoUpContinuous : .singlePageContinuous
        let direction: PDFDisplayDirection = spread ? .horizontal : .vertical
        guard view.displayMode != mode || view.displayDirection != direction else { return }
        let page = view.currentPage
        view.displayMode = mode
        view.displayDirection = direction
        if let page { view.go(to: page) }
    }
}

struct DocsActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
