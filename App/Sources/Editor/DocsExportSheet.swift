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
        fullBody: String? = nil,
        payload: DocsExportPayload? = nil
    ) -> Data {
        let fragments = payload?.fragments ?? DocsExportPlan.build(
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
            @MainActor
            func drawPaginatedText(_ text: String, font: UIFont, color: UIColor, strikethrough: Bool = false, indent: CGFloat = 0, blockID: UUID? = nil) {
                let drawW = max(120, contentWidth - indent)
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                if strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                let attrString = NSMutableAttributedString(string: text.isEmpty ? " " : text, attributes: attrs)
                payload?.source.emphasis(for: blockID, text: text, onto: attrString, base: font, selectionOnly: options.scope == .selection)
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
                    let lineText = attrString.attributedSubstring(from: charRange)
                    // Draw each pre-laid-out line at a point (never `draw(in:)`) so tall descenders
                    // such as `_` are never clipped or re-wrapped into a dropped fragment.
                    lineText.draw(at: CGPoint(x: margin + indent, y: cursorY))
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

            @MainActor
            func drawPhotos(_ photos: [VeritasImageObject]) {
                let lane = photos.count == 2 ? (contentWidth - 12) / 2 : contentWidth
                let images = photos.map { DocsExportPayload.photo($0, directory: assetDirectory) }
                let sizes = images.map { image -> CGSize in
                    guard let image else { return CGSize(width: lane, height: 44) }
                    let scale = min(lane / max(1, image.size.width), 320 / max(1, image.size.height))
                    return CGSize(width: image.size.width * scale, height: image.size.height * scale)
                }
                let height = sizes.map(\.height).max() ?? 44
                ensureSpace(height + 24)
                for i in photos.indices {
                    let x = margin + CGFloat(i) * (lane + 12)
                    let rect = CGRect(x: x + (lane - sizes[i].width) / 2, y: cursorY + 8,
                                      width: sizes[i].width, height: sizes[i].height)
                    if let image = images[i] { image.draw(in: rect) }
                    else {
                        ("Image unavailable" as NSString).draw(in: rect, withAttributes: [
                            .font: UIFont.italicSystemFont(ofSize: 11), .foregroundColor: mutedColor
                        ])
                    }
                }
                cursorY += height + 16
                atFreshPage = false
                for i in photos.indices {
                    guard let caption = photos[i].caption, !caption.isEmpty else { continue }
                    let prefix = photos.count == 2 ? (i == 0 ? "Left: " : "Right: ") : ""
                    drawPaginatedText(prefix + caption, font: UIFont.italicSystemFont(ofSize: 10.5), color: mutedColor)
                    cursorY += 4
                }
            }

            @MainActor
            func drawSketch(_ sketch: DocsSketchObject) {
                if let sURL = DocsExportPayload.localAsset(sketch.drawingFilename, directory: assetDirectory),
                   let data = try? Data(contentsOf: sURL),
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
                if let coverURL = DocsExportPayload.localAsset(coverName, directory: assetDirectory),
                   let cover = PDFAndExportManager.cachedDownsampledImage(at: coverURL, maxPixelEdge: 1600) {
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
                let titleSize: CGFloat = options.format == .image ? CGFloat(options.fontSize.titlePointSize) : 24
                drawPaginatedText(title, font: UIFont.systemFont(ofSize: titleSize, weight: .bold), color: fgColor)
                cursorY += 10
            }

            let bodyFont = UIFont.systemFont(ofSize: options.format == .image ? CGFloat(options.fontSize.bodyPointSize) : 12.5)
            var consumedPartner = false
            for (position, fragment) in fragments.enumerated() {
                if consumedPartner { consumedPartner = false; continue }
                switch fragment {
                case .line(let text, let blockID, let isDone, let depth):
                    let indent = CGFloat(min(depth, 4)) * 14
                    drawPaginatedText(text, font: bodyFont, color: isDone ? mutedColor : fgColor, strikethrough: isDone, indent: indent, blockID: blockID)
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
                    if position + 1 < fragments.count, case .image(let next) = fragments[position + 1],
                       imgObj.groupID != nil, imgObj.groupID == next.groupID,
                       imgObj.isAnchored, next.isAnchored, imgObj.anchorCharIndex == next.anchorCharIndex,
                       imgObj.displaySize != .large, next.displaySize != .large {
                        drawPhotos([imgObj, next])
                        consumedPartner = true
                    } else {
                        drawPhotos([imgObj])
                    }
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

}

/// The source pins the owner, revision, page and selection. Generation also
/// changes when the user revokes and then restores the same consent.
struct DocsExportRequest: Equatable {
    let sourceID: UUID
    let generation: UUID
    let options: DocsExportOptions
    let includeSubpages: Bool
}

/// Frozen inputs keep preview, copy, print and sharing on the same pane revision.
struct DocsExportSheet: View {
    let source: DocsExportSource
    let store: CollectionStore
    let assetDirectory: URL
    let isCurrent: () -> Bool
    let onExportVeritas: () -> Void
    private var document: VeritasDocument { source.document }

    init(source: DocsExportSource, store: CollectionStore, assetDirectory: URL, isCurrent: @escaping () -> Bool,
         onExportVeritas: @escaping () -> Void) {
        self.source = source
        self.store = store
        self.assetDirectory = assetDirectory
        self.isCurrent = isCurrent
        self.onExportVeritas = onExportVeritas
        _options = State(initialValue: DocsExportOptions(scope: source.initialScope))
    }

    @Environment(\.dismiss) private var dismiss
    @State private var options: DocsExportOptions
    @State private var shareURL: URL?
    @State private var exportError: String?
    @State private var copiedFeedback = false
    @State private var confirmFullBackup = false
    @State private var includeSubpages = true
    @State private var requestID = UUID()
    @State private var completed: DocsExportRequest?
    private var request: DocsExportRequest {
        DocsExportRequest(sourceID: source.id, generation: requestID, options: options, includeSubpages: includeSubpages)
    }
    @State private var previews = [UUID: DocsExportRows]()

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

    private var ready: Bool { isCurrent() && (!options.includeCollectionPreviews || completed == request) }

    private var payload: DocsExportPayload {
        DocsExportPayload(source: source, options: options, includeSubpages: includeSubpages,
                          previews: ready ? previews : [:])
    }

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
        completed = nil
        shareURL = nil
        confirmFullBackup = false
        previews.removeAll()
        exportError = nil
        copiedFeedback = false
    }

    private var warnings: [String] {
        var notes = ["Linked notes, standalone boards and record bodies are excluded from this preview."]
        let parts = payload.fragments
        if !options.includeCollectionPreviews && !references.isEmpty {
            notes.append("Collection records are omitted until you enable previews.")
        }
        if parts.contains(where: { if case .whiteboardBadge = $0 { return true }; return false }) {
            notes.append("Whiteboards export as labels only. Board contents stay private.")
        }
        if parts.contains(where: { if case .file = $0 { return true }; return false }) {
            notes.append("Only TextBundle includes original attached files. Check their contents before sharing.")
        }
        if parts.contains(where: { if case .table(let table) = $0 { return table.columns > 8 }; return false }) {
            notes.append("Wide tables can wrap or clip on fixed pages.")
        }
        if options.format != .pdf && options.format != .image &&
            parts.contains(where: { part in
                switch part { case .image, .sketch: return true; default: return false }
            }) {
            notes.append("Images and sketches use text labels here. TextBundle also includes visual assets.")
        }
        if options.scope == .selection {
            notes.append("Text selections include visible text only. Block selections also include their visible attachments.")
        }
        if options.format == .image {
            notes.append("PNG renders print pages in one image. Fixed aspect ratios show the first page only.")
        }
        if options.includeCollectionPreviews && ready && references.contains(where: { previews[$0.id] == nil }) {
            notes.append(DocsExportRows.unavailable)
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
            .onChange(of: options) { _, _ in copiedFeedback = false }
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
                    guard isCurrent() else { return }
                    onExportVeritas()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This exports the entire note, including all subpages and private attachments. Preview limits do not apply. Linked Collections and standalone boards remain references and need separate backups.")
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    DocsActivityShareSheet(items: [shareURL])
                }
            }
            .task(id: frozen) {
                guard frozen.options.includeCollectionPreviews, frozen == request, isCurrent() else { return }
                do {
                    let rows = try await DocsExportRows.load(references, store: store)
                    guard !Task.isCancelled, frozen == request, isCurrent() else { return }
                    previews = rows
                    completed = frozen
                } catch {
                    if !Task.isCancelled, frozen == request, isCurrent() { resetPreviews() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
                guard options.includeCollectionPreviews, let id = event.object as? UUID,
                      references.contains(where: { $0.collectionID == id }) else { return }
                resetPreviews()
                exportError = "A Collection changed. Enable previews again to review the latest saved view."
            }
        }
    }

    // MARK: - Preview Pane

    private var previewPane: some View {
        Group {
            if !isCurrent() {
                Text("The note or pane changed. Close Export and reopen it from the intended page.")
            } else if !ready {
                ProgressView("Preparing saved views...")
            } else {
                let output = payload
                switch options.format {
                case .pdf:
                    DocsPDFPreviewRepresentable(data: output.pdf(directory: assetDirectory)).padding(16)
                case .image:
                    if let result = output.png(directory: assetDirectory) {
                        ScrollView {
                            VStack(spacing: 10) {
                                if result.wasTruncated {
                                    Label("Image cropped. Choose Fit Document or PDF to include more content.",
                                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                                }
                                Image(uiImage: result.image).resizable().scaledToFit().shadow(radius: 6)
                            }.padding(20)
                        }
                    } else { Text("Image preview unavailable.") }
                case .markdown: textPreview(output.text(.markdown))
                case .html: textPreview(output.text(.html))
                case .rtf:
                    ScrollView { Text(AttributedString(output.richText())).textSelection(.enabled).padding() }
                case .plainText: textPreview(output.text(.plain))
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
                        Text("Root page only. Unassigned media stays out.").font(.caption)
                    }
                }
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
                if options.format == .pdf || options.format == .image {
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
                    if hasChildren && includeSubpages {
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
                if !references.isEmpty {
                    Toggle("Include Collection Previews", isOn: Binding(
                        get: { options.includeCollectionPreviews },
                        set: { resetPreviews(enabled: $0) }))
                    Text("Saved filters and visible fields only. Up to 20 records, 8 fields, and 160 characters per value per view. Live search is ignored. Record bodies stay private.")
                        .font(.caption)
                    if options.includeCollectionPreviews && ready {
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
                    performExport()
                } label: {
                    Label("Export \(options.format.label)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!ready)

                if options.format == .markdown || options.format == .html || options.format == .plainText {
                    Button {
                        copyTextPayload()
                    } label: {
                        Label(copiedFeedback ? "Copied!" : "Copy Output", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!ready)
                }

                if options.format == .markdown {
                    Button {
                        performTextBundleExport()
                    } label: {
                        Label("Export TextBundle (.textbundle)", systemImage: "shippingbox")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!ready)
                }

                if options.format == .pdf {
                    Button {
                        printCurrentPDF()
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
                    Text(exportError).foregroundStyle(.red).font(.caption)
                }
            }
        }
    }

    private func performExport() {
        guard ready else { return }
        do {
            let output = payload
            let data: Data
            switch options.format {
            case .pdf: data = output.pdf(directory: assetDirectory)
            case .image:
                guard let png = output.png(directory: assetDirectory)?.image.pngData() else {
                    throw CollectionExportError.rendering
                }
                data = png
            case .markdown: data = Data(output.text(.markdown).utf8)
            case .html: data = Data(output.text(.html).utf8)
            case .plainText: data = Data(output.text(.plain).utf8)
            case .rtf:
                let rich = output.richText()
                data = try rich.data(from: NSRange(location: 0, length: rich.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            }
            guard !data.isEmpty else { throw CollectionExportError.rendering }
            let filename = DocsExportBuilder.sanitizedFilename(title: output.title, format: options.format)
            shareURL = try DocsExportRenderer.writeTemporaryFile(data: data, filename: filename)
            exportError = nil
        } catch { exportError = error.localizedDescription }
    }

    private func performTextBundleExport() {
        guard ready else { return }
        do {
            shareURL = try payload.writeBundle(directory: assetDirectory)
            exportError = nil
        } catch { exportError = error.localizedDescription }
    }

    private func copyTextPayload() {
        guard ready else { return }
        switch options.format {
        case .markdown: UIPasteboard.general.string = payload.text(.markdown)
        case .html: UIPasteboard.general.string = payload.text(.html)
        default: UIPasteboard.general.string = payload.text(.plain)
        }
        copiedFeedback = true
    }

    private func printCurrentPDF() {
        guard ready else { return }
        let data = payload.pdf(directory: assetDirectory)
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
