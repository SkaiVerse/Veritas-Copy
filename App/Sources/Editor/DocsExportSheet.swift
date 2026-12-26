import SwiftUI
import UIKit
import PDFKit
import PencilKit
import DocumentModel

/// Pure UIKit renderer producing real preview & share payloads for `DocsExportSheet`.
/// Never writes to disk until the user explicitly taps Export or Share (Cancel is inert).
@MainActor
enum DocsExportRenderer {
    struct ImageRenderResult {
        let image: UIImage
        let wasTruncated: Bool
    }

    static func renderPDF(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        assetDirectory: URL,
        collectionSummaries: [String] = [],
        activePageID: UUID? = nil,
        fullBody: String? = nil
    ) -> Data {
        let plan = DocsExportPlan.build(
            document: document,
            title: title,
            body: (options.scope == .activePage && activePageID != nil) ? (fullBody ?? body) : body,
            scope: options.scope,
            activePageID: activePageID,
            selectedText: options.scope == .selection ? body : nil,
            selectedBlockLines: nil,
            newPagePerSubpage: options.newPagePerSubpage,
            includeCollectionPreviews: options.includeCollectionPreviews
        )
        let size = options.pageSizePoints
        let pageBounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let margin: CGFloat = 44
        let contentWidth = pageBounds.width - margin * 2
        let bgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1) : .white
        let fgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let mutedColor: UIColor = options.useDarkAppearance ? UIColor(white: 0.65, alpha: 1) : UIColor(white: 0.42, alpha: 1)
        let accentColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.40, green: 0.66, blue: 1.0, alpha: 1) : UIColor(red: 0.09, green: 0.41, blue: 0.85, alpha: 1)
        let gridStroke: UIColor = options.useDarkAppearance ? UIColor(white: 0.32, alpha: 1) : UIColor(white: 0.78, alpha: 1)
        let headerFill: UIColor = options.useDarkAppearance ? UIColor(white: 0.16, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        let cardFill: UIColor = options.useDarkAppearance ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.96, alpha: 1)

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
            var cursorY: CGFloat = margin
            var atFreshPage = true

            func beginNewPage() {
                ctx.beginPage()
                pageNumber += 1
                bgColor.setFill()
                ctx.cgContext.fill(pageBounds)
                cursorY = margin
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
                    at: CGPoint(x: (pageBounds.width - sz.width) * 0.5, y: pageBounds.height - margin * 0.62),
                    withAttributes: attrs
                )
            }

            func ensureSpace(_ height: CGFloat) {
                if cursorY + height > pageBounds.height - margin && !atFreshPage {
                    drawFooter()
                    beginNewPage()
                }
            }

            /// Splits any paragraph taller than one page cleanly across page breaks (8O.1 / G3).
            func drawPaginatedText(_ text: String, font: UIFont, color: UIColor, strikethrough: Bool = false, indent: CGFloat = 0) {
                let drawW = max(120, contentWidth - indent)
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                if strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                let attrString = NSAttributedString(string: text.isEmpty ? " " : text, attributes: attrs)
                let storage = NSTextStorage(attributedString: attrString)
                let layout = NSLayoutManager()
                storage.addLayoutManager(layout)
                let container = NSTextContainer(size: CGSize(width: drawW, height: .greatestFiniteMagnitude))
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                layout.ensureLayout(for: container)

                var glyphIndex = 0
                let totalGlyphs = layout.numberOfGlyphs
                if totalGlyphs == 0 {
                    ensureSpace(font.lineHeight)
                    cursorY += font.lineHeight * 0.7
                    atFreshPage = false
                    return
                }
                while glyphIndex < totalGlyphs {
                    var lineRange = NSRange(location: 0, length: 0)
                    let frag = layout.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
                    let lineH = max(font.lineHeight + 2, ceil(frag.height))
                    if cursorY + lineH > pageBounds.height - margin {
                        drawFooter(); beginNewPage()
                    }
                    let charRange = layout.characterRange(forGlyphRange: lineRange, actualGlyphRange: nil)
                    let lineText = (attrString.string as NSString).substring(with: charRange)
                    // Draw each pre-laid-out line at a point (never `draw(in:)`) so tall descenders
                    // such as `_` are never clipped or re-wrapped into a dropped fragment.
                    (lineText as NSString).draw(at: CGPoint(x: margin + indent, y: cursorY), withAttributes: attrs)
                    cursorY += lineH
                    atFreshPage = false
                    glyphIndex = NSMaxRange(lineRange)
                }
            }

            func drawTableHeaderRow(_ table: VeritasTableObject, colW: CGFloat, font: UIFont, pad: CGFloat) {
                let cols = max(1, table.columns)
                var maxH: CGFloat = 22
                for c in 0..<cols {
                    let txt = table.cell(row: 0, col: c).text as NSString
                    let rect = txt.boundingRect(with: CGSize(width: max(12, colW - pad * 2), height: 400),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                attributes: [.font: font], context: nil)
                    maxH = max(maxH, ceil(rect.height) + pad * 2)
                }
                ensureSpace(maxH)
                for c in 0..<cols {
                    let cellRect = CGRect(x: margin + CGFloat(c) * colW, y: cursorY, width: colW, height: maxH)
                    headerFill.setFill()
                    ctx.cgContext.fill(cellRect)
                    gridStroke.setStroke()
                    ctx.cgContext.setLineWidth(0.6)
                    ctx.cgContext.stroke(cellRect)
                    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fgColor]
                    (table.cell(row: 0, col: c).text as NSString).draw(in: cellRect.insetBy(dx: pad, dy: pad), withAttributes: attrs)
                }
                cursorY += maxH
                atFreshPage = false
            }

            func drawTableGrid(_ table: VeritasTableObject) {
                let cols = max(1, table.columns)
                let rows = max(1, table.rows)
                let colW = contentWidth / CGFloat(cols)
                let rowFont = UIFont.systemFont(ofSize: min(11, max(8.5, contentWidth / CGFloat(cols) / 8.0)))
                let headerFont = UIFont.systemFont(ofSize: rowFont.pointSize, weight: .semibold)
                let pad: CGFloat = 5
                cursorY += 8
                for r in 0..<rows {
                    let isHeader = (r == 0 && table.hasHeaderRow)
                    let f = isHeader ? headerFont : rowFont
                    var maxH: CGFloat = 22
                    for c in 0..<cols {
                        let txt = table.cell(row: r, col: c).text as NSString
                        let rect = txt.boundingRect(with: CGSize(width: max(12, colW - pad * 2), height: 400),
                                                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                    attributes: [.font: f], context: nil)
                        maxH = max(maxH, ceil(rect.height) + pad * 2)
                    }
                    if cursorY + maxH > pageBounds.height - margin && !atFreshPage {
                        drawFooter(); beginNewPage()
                        // Repeat header row cleanly across vertical page splits (10 Nested export.md).
                        if table.hasHeaderRow && r > 0 {
                            drawTableHeaderRow(table, colW: colW, font: headerFont, pad: pad)
                        }
                    }
                    for c in 0..<cols {
                        let cellRect = CGRect(x: margin + CGFloat(c) * colW, y: cursorY, width: colW, height: maxH)
                        if isHeader {
                            headerFill.setFill()
                            ctx.cgContext.fill(cellRect)
                        }
                        gridStroke.setStroke()
                        ctx.cgContext.setLineWidth(0.6)
                        ctx.cgContext.stroke(cellRect)
                        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: fgColor]
                        (table.cell(row: r, col: c).text as NSString).draw(
                            in: cellRect.insetBy(dx: pad, dy: pad),
                            withAttributes: attrs
                        )
                    }
                    cursorY += maxH
                    atFreshPage = false
                }
                cursorY += 10
            }

            func drawImage(_ imgObj: VeritasImageObject) {
                let imgURL = PDFAndExportManager.resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                guard let baseImage = PDFAndExportManager.cachedDownsampledImage(at: imgURL, maxPixelEdge: 1600) else {
                    ensureSpace(28)
                    drawPaginatedText("Missing image: \(imgObj.assetFilename)", font: UIFont.italicSystemFont(ofSize: 10.5), color: mutedColor)
                    cursorY += 4
                    return
                }
                let ratio = baseImage.size.width > 0 ? min(1, contentWidth / baseImage.size.width) : 1
                let drawW = max(120, min(contentWidth, baseImage.size.width * ratio))
                let aspect = baseImage.size.width > 0 ? (baseImage.size.height / baseImage.size.width) : 0.65
                let drawH = min(320, max(90, drawW * aspect))
                ensureSpace(drawH + 24)
                let imgRect = CGRect(x: margin, y: cursorY + 8, width: drawW, height: drawH)
                baseImage.draw(in: imgRect)
                if let markupName = imgObj.markupFilename {
                    let mURL = PDFAndExportManager.resolveAssetURL(filename: markupName, assetDirectory: assetDirectory)
                    if let mData = try? Data(contentsOf: mURL),
                       let drawing = try? PKDrawing(data: mData),
                       !drawing.strokes.isEmpty {
                        // 8O.4 / G11: Match canonical authored canvas rect when saved; preserve legacy fallback.
                        let sourceRect: CGRect = {
                            if let cw = imgObj.markupCanvasWidth, let ch = imgObj.markupCanvasHeight, cw > 1, ch > 1 {
                                return CGRect(origin: .zero, size: CGSize(width: cw, height: ch))
                            }
                            return drawing.bounds.union(CGRect(origin: .zero, size: CGSize(width: 1000, height: 1000)))
                        }()
                        let overlay = drawing.image(from: sourceRect, scale: 1.0)
                        overlay.draw(in: imgRect)
                    }
                }
                cursorY += drawH + 16
                atFreshPage = false
                if let cap = imgObj.caption, !cap.isEmpty {
                    drawPaginatedText(cap, font: UIFont.italicSystemFont(ofSize: 10.5), color: mutedColor)
                    cursorY += 4
                }
            }

            func drawSketch(_ sketch: DocsSketchObject) {
                let sURL = PDFAndExportManager.resolveAssetURL(filename: sketch.drawingFilename, assetDirectory: assetDirectory)
                if let data = try? Data(contentsOf: sURL),
                   let drawing = try? PKDrawing(data: data),
                   !drawing.strokes.isEmpty {
                    let drawH: CGFloat = 150
                    ensureSpace(drawH + 28)
                    let rect = CGRect(x: margin, y: cursorY + 6, width: min(contentWidth, 360), height: drawH)
                    cardFill.setFill()
                    UIBezierPath(roundedRect: rect, cornerRadius: 8).fill()
                    gridStroke.setStroke()
                    let border = UIBezierPath(roundedRect: rect, cornerRadius: 8)
                    border.lineWidth = 0.7
                    border.stroke()
                    let src = CGRect(origin: .zero, size: CGSize(width: max(100, sketch.canvasWidth), height: max(100, sketch.canvasHeight)))
                        .union(drawing.bounds)
                    drawing.image(from: src, scale: 1.0).draw(in: rect.insetBy(dx: 6, dy: 6))
                    cursorY += drawH + 12
                    drawPaginatedText("Sketch: \(sketch.title)", font: UIFont.italicSystemFont(ofSize: 10), color: mutedColor)
                    cursorY += 4
                } else {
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
                let coverURL = PDFAndExportManager.resolveAssetURL(filename: coverName, assetDirectory: assetDirectory)
                if let cover = PDFAndExportManager.cachedDownsampledImage(at: coverURL, maxPixelEdge: 1600) {
                    let coverRect = CGRect(x: margin, y: cursorY, width: contentWidth, height: 140)
                    ctx.cgContext.saveGState()
                    UIBezierPath(roundedRect: coverRect, cornerRadius: 10).addClip()
                    cover.draw(in: coverRect)
                    ctx.cgContext.restoreGState()
                    cursorY += 154
                    atFreshPage = false
                }
            }

            if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                drawPaginatedText(title, font: UIFont.systemFont(ofSize: 24, weight: .bold), color: fgColor)
                cursorY += 10
            }

            let bodyFont = UIFont.systemFont(ofSize: 12.5)
            for fragment in plan.fragments {
                switch fragment {
                case .line(let text, _, let isDone, let depth):
                    let indent = CGFloat(min(depth, 4)) * 14
                    drawPaginatedText(text, font: bodyFont, color: isDone ? mutedColor : fgColor, strikethrough: isDone, indent: indent)
                case .pageBreak:
                    // Coalesce immediately after a fresh sheet start; explicit subsequent breaks advance.
                    if !atFreshPage {
                        drawFooter()
                        beginNewPage()
                    }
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
                case .image(let imgObj):
                    drawImage(imgObj)
                case .file(let file):
                    let kb = max(1, Int((Double(file.byteCount) / 1024.0).rounded()))
                    drawBadge(label: "Attachment: \(file.displayName)",
                              subtitle: "\(file.fileExtension.uppercased()) · \(kb) KB · Original stays in Veritas")
                case .sketch(let sketch):
                    drawSketch(sketch)
                case .linkCard(let card):
                    let url = URL(string: card.urlString)
                    drawBadge(label: card.title.isEmpty ? card.urlString : card.title,
                              subtitle: card.urlString, url: url)
                case .collection(_, let idx):
                    if collectionSummaries.indices.contains(idx) {
                        drawPaginatedText(collectionSummaries[idx], font: UIFont.monospacedSystemFont(ofSize: 10, weight: .regular), color: fgColor)
                        cursorY += 4
                    } else if options.includeCollectionPreviews {
                        drawPaginatedText("Linked Collection \(idx + 1) — preview data unavailable.",
                                          font: UIFont.italicSystemFont(ofSize: 10.5), color: mutedColor)
                        cursorY += 4
                    }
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
        guard !internalLinks.isEmpty || !externalLinks.isEmpty,
              let pdfDoc = PDFDocument(data: rawPDF) else {
            return rawPDF
        }
        let border = PDFBorder()
        border.lineWidth = 0
        for link in internalLinks {
            guard let sourcePage = pdfDoc.page(at: link.sourcePage) else { continue }
            let resolvedAnchor: Anchor? = link.isReturn
                ? (returnTargets[link.target] ?? link.fallback.flatMap { destinations[$0] })
                : destinations[link.target]
            guard let anchor = resolvedAnchor,
                  let destPage = pdfDoc.page(at: anchor.pageIndex) else { continue }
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
            guard let sourcePage = pdfDoc.page(at: ext.sourcePage) else { continue }
            let srcH = sourcePage.bounds(for: .mediaBox).height
            let pdfRect = CGRect(x: ext.rect.minX, y: srcH - ext.rect.maxY, width: ext.rect.width, height: ext.rect.height)
            let ann = PDFAnnotation(bounds: pdfRect, forType: .link, withProperties: nil)
            ann.border = border
            ann.action = PDFActionURL(url: ext.url)
            sourcePage.addAnnotation(ann)
        }
        return pdfDoc.dataRepresentation() ?? rawPDF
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
        let bgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .white
        let fgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1) : UIColor(white: 0.08, alpha: 1)

        let coverImage: UIImage? = {
            guard options.showCover, options.scope == .wholeDocument,
                  let dir = assetDirectory,
                  let name = document?.textPageStyle?.coverFilename else { return nil }
            let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: dir)
            return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 1200)
        }()
        let coverH: CGFloat = coverImage != nil ? 168 : 0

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
                coverImage.draw(in: cRect)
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
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(filename)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Writes an offline TextBundle v2 directory (`info.json`, `text.md`, collision-safe `assets/`) (8P.7 / G20).
    static func writeTextBundle(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        assetDirectory: URL
    ) throws -> URL {
        let manifest = DocsTextBundleManifest.build(title: title, body: body, document: document, options: options)
        let stem = DocsExportBuilder.sanitizedFilename(title: title, format: .markdown)
            .replacingOccurrences(of: ".md", with: "")
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("\(stem).textbundle", isDirectory: true)
        let assetsURL = bundleURL.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        try Data(manifest.infoJSON.utf8).write(to: bundleURL.appendingPathComponent("info.json"), options: .atomic)
        try Data(manifest.markdown.utf8).write(to: bundleURL.appendingPathComponent("text.md"), options: .atomic)
        for entry in manifest.assets {
            let src = PDFAndExportManager.resolveAssetURL(filename: entry.sourceFilename, assetDirectory: assetDirectory)
            let name = (entry.bundleRelativePath as NSString).lastPathComponent
            let dst = assetsURL.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: src.path) {
                try? FileManager.default.copyItem(at: src, to: dst)
            }
        }
        return bundleURL
    }
}

/// Craft V29 / V43 unified two-pane Scoped Export & Preview sheet for modern Docs (`!classicToolbars`).
/// Zero paywalls; Cancel never writes or shares any file; fail-closed on missing selection/page scope (G2).
struct DocsExportSheet: View {
    let document: VeritasDocument
    let wholeBody: String
    let activePageTitle: String?
    /// G26: Children-only body (never duplicates `activePageTitle`).
    let activePageBody: String?
    var activePageID: UUID? = nil
    let selectedText: String?
    let selectedBlockLines: [String]?
    let assetDirectory: URL
    let onExportVeritas: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options = DocsExportOptions()
    @State private var shareURL: URL?
    @State private var exportError: String?
    @State private var copiedFeedback = false
    @State private var confirmFullBackup = false

    private var availableScopes: [DocsExportScope] {
        var list: [DocsExportScope] = [.wholeDocument]
        if activePageBody != nil { list.append(.activePage) }
        if (selectedBlockLines?.isEmpty == false) ||
            (selectedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) {
            list.append(.selection)
        }
        return list
    }

    private var scoped: DocsExportScopedContent {
        DocsExportScopedContent.resolve(
            scope: options.scope,
            documentTitle: document.title,
            wholeBody: wholeBody,
            activePageTitle: activePageTitle,
            activePageChildrenBody: activePageBody,
            selectedText: selectedText,
            selectedBlockLines: selectedBlockLines
        )
    }

    private var exportPlan: DocsExportPlan {
        DocsExportPlan.build(
            document: document,
            title: scoped.title,
            body: (options.scope == .activePage && activePageID != nil) ? wholeBody : scoped.body,
            scope: options.scope,
            activePageID: activePageID,
            selectedText: selectedText,
            selectedBlockLines: selectedBlockLines,
            newPagePerSubpage: options.newPagePerSubpage,
            includeCollectionPreviews: options.includeCollectionPreviews
        )
    }

    private var collectionSummaries: [String] {
        guard options.includeCollectionPreviews, options.scope == .wholeDocument else { return [] }
        return document.collectionReferences.enumerated().map { idx, ref in
            "Collection \(idx + 1) (ID: \(ref.collectionID.uuidString.prefix(8))) — use Manage Collections → Export Note with Previews for full table rows."
        }
    }

    private var warnings: [String] {
        DocsExportBuilder.omissionWarnings(
            for: document,
            options: options,
            collectionPreviewAvailable: !collectionSummaries.isEmpty
        )
    }

    var body: some View {
        NavigationStack {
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
            .navigationTitle("Export \(options.format.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .confirmationDialog(
                "Export Full Document Backup?",
                isPresented: $confirmFullBackup,
                titleVisibility: .visible
            ) {
                Button("Export Full Note (.veritas)") {
                    dismiss()
                    onExportVeritas()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Editable .veritas backups always include the entire document, not just the selected \(options.scope.label.lowercased()).")
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    DocsActivityShareSheet(items: [shareURL])
                }
            }
            .onAppear {
                if (selectedBlockLines?.isEmpty == false) ||
                    (selectedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) {
                    options.scope = .selection
                } else if activePageBody != nil {
                    options.scope = .activePage
                }
            }
        }
    }

    // MARK: - Preview Pane

    private var previewPane: some View {
        Group {
            if !scoped.isAvailable {
                ContentUnavailableView(
                    "Scope Unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(scoped.unavailableReason ?? "Selected scope could not be resolved.")
                )
            } else {
                switch options.format {
                case .pdf:
                    let pdfData = DocsExportRenderer.renderPDF(
                        title: scoped.title, body: scoped.body, document: document,
                        options: options, assetDirectory: assetDirectory,
                        collectionSummaries: collectionSummaries,
                        activePageID: activePageID, fullBody: wholeBody
                    )
                    DocsPDFPreviewRepresentable(data: pdfData)
                        .padding(16)
                case .image:
                    let result = DocsExportRenderer.renderImage(
                        title: scoped.title, body: scoped.body,
                        document: document, assetDirectory: assetDirectory,
                        options: options
                    )
                    ScrollView {
                        VStack(spacing: 10) {
                            Image(uiImage: result.image)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                            if result.wasTruncated {
                                Label("Content exceeds the chosen image aspect height; switch to Fit Document or PDF for full output.", systemImage: "exclamationmark.triangle")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(20)
                    }
                case .markdown:
                    textPreview(DocsExportBuilder.buildMarkdown(
                        title: scoped.title, body: scoped.body, document: document,
                        options: options, collectionSummaries: collectionSummaries
                    ))
                case .html:
                    textPreview(DocsExportBuilder.buildHTML(
                        title: scoped.title, body: scoped.body, document: document,
                        options: options, collectionSummaries: collectionSummaries
                    ))
                case .rtf, .plainText:
                    textPreview(DocsExportBuilder.buildPlainText(title: scoped.title, body: scoped.body, options: options))
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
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
                Picker("Export Scope", selection: $options.scope) {
                    ForEach(availableScopes, id: \.rawValue) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Format") {
                Picker("Format", selection: $options.format) {
                    ForEach(DocsExportFormat.allCases, id: \.rawValue) { fmt in
                        Label(fmt.label, systemImage: fmt.systemImage).tag(fmt)
                    }
                }
                Text("Word (.docx) writing is not yet supported offline; use RTF or PDF instead.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Options") {
                Toggle("Show Title", isOn: $options.showTitle)
                if options.scope == .wholeDocument && document.textPageStyle?.coverFilename != nil &&
                    (options.format == .pdf || options.format == .image) {
                    Toggle("Show Cover", isOn: $options.showCover)
                }
                if options.format == .pdf {
                    Picker("Paper Size", selection: $options.paperSize) {
                        ForEach(DocsExportPaperSize.allCases, id: \.rawValue) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                    Picker("Orientation", selection: $options.orientation) {
                        ForEach(DocsExportOrientation.allCases, id: \.rawValue) { o in
                            Text(o.label).tag(o)
                        }
                    }
                    Toggle("Show Page Numbers", isOn: $options.showPageNumbers)
                    if exportPlan.summary.hasNestedPages {
                        Toggle("New page for each subpage", isOn: $options.newPagePerSubpage)
                    }
                }
                if options.format == .image {
                    Picker("Aspect Ratio", selection: $options.imageAspect) {
                        ForEach(DocsExportImageAspect.allCases, id: \.rawValue) { aspect in
                            Text(aspect.label).tag(aspect)
                        }
                    }
                    Picker("Font Size", selection: $options.fontSize) {
                        ForEach(DocsExportFontSize.allCases, id: \.rawValue) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                }
                if options.format == .markdown {
                    Toggle("Properties as Frontmatter", isOn: $options.includeFrontmatter)
                }
                if options.format == .pdf || options.format == .image || options.format == .html {
                    Toggle("Dark Appearance", isOn: $options.useDarkAppearance)
                }
                if options.scope == .wholeDocument && !document.collectionReferences.isEmpty {
                    Toggle("Include Collection Previews", isOn: $options.includeCollectionPreviews)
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
                    performExport()
                } label: {
                    Label("Export \(options.format.label)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!scoped.isAvailable)

                if options.format == .markdown || options.format == .html || options.format == .plainText {
                    Button {
                        copyTextPayload()
                    } label: {
                        Label(copiedFeedback ? "Copied!" : "Copy Output", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!scoped.isAvailable)
                }

                if options.format == .markdown {
                    Button {
                        performTextBundleExport()
                    } label: {
                        Label("Export TextBundle (.textbundle)", systemImage: "shippingbox")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!scoped.isAvailable)
                }

                if options.format == .pdf {
                    Button {
                        printCurrentPDF()
                    } label: {
                        Label("Print", systemImage: "printer")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!scoped.isAvailable)
                }

                Button("Export Full Note Backup (.veritas)", systemImage: "archivebox") {
                    if options.scope == .wholeDocument {
                        dismiss()
                        onExportVeritas()
                    } else {
                        confirmFullBackup = true
                    }
                }
            }

            if let exportError {
                Section {
                    Text(exportError).foregroundStyle(.red).font(.caption)
                }
            }
        }
    }

    private func buildPayloadData() -> Data {
        switch options.format {
        case .pdf:
            return DocsExportRenderer.renderPDF(
                title: scoped.title, body: scoped.body, document: document,
                options: options, assetDirectory: assetDirectory,
                collectionSummaries: collectionSummaries,
                activePageID: activePageID, fullBody: wholeBody
            )
        case .image:
            return DocsExportRenderer.renderImage(
                title: scoped.title, body: scoped.body,
                document: document, assetDirectory: assetDirectory,
                options: options
            ).image.pngData() ?? Data()
        case .markdown:
            return Data(DocsExportBuilder.buildMarkdown(
                title: scoped.title, body: scoped.body, document: document,
                options: options, collectionSummaries: collectionSummaries
            ).utf8)
        case .html:
            return Data(DocsExportBuilder.buildHTML(
                title: scoped.title, body: scoped.body, document: document,
                options: options, collectionSummaries: collectionSummaries
            ).utf8)
        case .rtf:
            return DocsExportRenderer.renderRTFData(title: scoped.title, body: scoped.body, options: options)
        case .plainText:
            return Data(DocsExportBuilder.buildPlainText(title: scoped.title, body: scoped.body, options: options).utf8)
        }
    }

    private func performExport() {
        guard scoped.isAvailable else {
            exportError = scoped.unavailableReason ?? "Selected scope unavailable."
            return
        }
        do {
            let filename = DocsExportBuilder.sanitizedFilename(title: scoped.title, format: options.format)
            let data = buildPayloadData()
            shareURL = try DocsExportRenderer.writeTemporaryFile(data: data, filename: filename)
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func performTextBundleExport() {
        guard scoped.isAvailable else {
            exportError = scoped.unavailableReason ?? "Selected scope unavailable."
            return
        }
        do {
            shareURL = try DocsExportRenderer.writeTextBundle(
                title: scoped.title,
                body: scoped.body,
                document: document,
                options: options,
                assetDirectory: assetDirectory
            )
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func copyTextPayload() {
        guard scoped.isAvailable else { return }
        let output: String
        switch options.format {
        case .markdown:
            output = DocsExportBuilder.buildMarkdown(
                title: scoped.title, body: scoped.body, document: document,
                options: options, collectionSummaries: collectionSummaries
            )
        case .html:
            output = DocsExportBuilder.buildHTML(
                title: scoped.title, body: scoped.body, document: document,
                options: options, collectionSummaries: collectionSummaries
            )
        default:
            output = DocsExportBuilder.buildPlainText(title: scoped.title, body: scoped.body, options: options)
        }
        UIPasteboard.general.string = output
        copiedFeedback = true
    }

    private func printCurrentPDF() {
        guard scoped.isAvailable else { return }
        let data = DocsExportRenderer.renderPDF(
            title: scoped.title, body: scoped.body, document: document,
            options: options, assetDirectory: assetDirectory,
            collectionSummaries: collectionSummaries,
            activePageID: activePageID, fullBody: wholeBody
        )
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = scoped.title
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true, completionHandler: nil)
    }
}

private struct DocsPDFPreviewRepresentable: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        uiView.document = PDFDocument(data: data)
    }
}

private struct DocsActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
