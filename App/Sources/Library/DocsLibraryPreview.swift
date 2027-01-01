import UIKit
import SwiftUI
import DocumentModel

/// Render from the same immutable document snapshot as the existing thumbnail
/// pipeline. Never open a record, child Doc or board to populate a Library card.
enum DocsLibraryPreview {
    struct Row {
        let block: TextBlock?
        let text: String
        let offsets: NSRange
    }

    static func rows(_ doc: VeritasDocument) -> [Row] {
        let prefix = doc.richBodyPlainText.prefix(512)
        var start = prefix.startIndex
        var result = [Row]()
        var offset = 0
        var index = 0
        func append(_ end: String.Index) {
            let line = prefix[start..<end]
            let length = line.utf16.count
            let range = NSRange(location: offset, length: length)
            offset += length
            defer { index += 1 }
            var block: TextBlock?
            if let blocks = doc.textBlocks, !blocks.isEmpty {
                guard blocks.indices.contains(index), blocks[index].depth == 0 else { return }
                block = blocks[index]
            }
            let text = line.replacingOccurrences(of: "\u{FFFC}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(Row(block: block, text: text, offsets: range))
        }
        for i in prefix.indices {
            let ch = prefix[i]
            if ch == "\n" || ch == "\r" || ch == "\r\n" || ch == "\u{2029}" {
                append(i)
                if result.count == 12 { return result }
                offset += String(ch).utf16.count
                start = prefix.index(after: i)
            }
        }
        append(prefix.endIndex)
        return result
    }

    static func draw(_ doc: VeritasDocument, in cg: CGContext, size: CGSize, store: VeritasLibraryStore) {
        let style = doc.textPageStyle ?? TextPageStyle()
        let paper = DocsPageLayout.effectivePaperUIColor(paper: doc.paperColor, style: style)
        let ink = DocsPageLayout.uiColor(hex: style.textColorHex) ??
            DocsWritingPalette.defaultInk(dark: DocsPageLayout.isDarkColor(paper))
        let bounds = CGRect(origin: .zero, size: size)
        let directory = store.assetDirectory(for: doc.id)
        func image(_ name: String?) -> UIImage? {
            guard let name, let url = DocsExportFiles.localAsset(name, directory: directory) else { return nil }
            return PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 560)
        }
        func paint(_ photo: UIImage, _ rect: CGRect, position: CGFloat = 0.5, fit: Bool = false) {
            guard photo.size.width > 0, photo.size.height > 0 else { return }
            let sx = rect.width / photo.size.width, sy = rect.height / photo.size.height
            let scale = fit ? min(sx, sy) : max(sx, sy)
            let w = photo.size.width * scale, h = photo.size.height * scale
            cg.saveGState()
            cg.clip(to: rect)
            photo.draw(in: CGRect(x: rect.midX - w / 2, y: rect.minY + (rect.height - h) * position,
                                  width: w, height: h))
            cg.restoreGState()
        }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setFillColor(paper.cgColor)
        cg.fill(bounds)
        let kind = style.backdropKind ?? .none
        let first = DocsPageLayout.uiColor(hex: style.backdropPrimaryHex) ?? paper
        switch kind {
        case .solid:
            cg.setFillColor(first.cgColor)
            cg.fill(bounds)
        case .gradient:
            let last = DocsPageLayout.uiColor(hex: style.backdropSecondaryHex) ?? first
            let points = DocsPageLayout.gradientPoints(style)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [first.cgColor, last.cgColor] as CFArray, locations: nil) {
                cg.drawLinearGradient(gradient,
                    start: CGPoint(x: points.start.x * size.width, y: points.start.y * size.height),
                    end: CGPoint(x: points.end.x * size.width, y: points.end.y * size.height), options: [])
            }
        case .image:
            if let photo = image(style.backdropFilename) { paint(photo, bounds) }
        case .none: break
        }
        if kind != .none, style.backdropEffect == .faded,
           let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [paper.withAlphaComponent(0).cgColor,
                                          paper.withAlphaComponent(0.88).cgColor, paper.cgColor] as CFArray,
                                 locations: nil) {
            cg.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        let sheet = kind == .none ? bounds : bounds.insetBy(dx: 16, dy: 10)
        UIBezierPath(roundedRect: sheet, cornerRadius: 7).addClip()
        cg.setFillColor(paper.cgColor)
        cg.fill(sheet)
        let body = sheet.insetBy(dx: 12, dy: 9)
        var y = body.minY
        if let cover = image(style.coverFilename) {
            paint(cover, CGRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: 49),
                  position: CGFloat(style.coverPosition))
            y = sheet.minY + 56
        }
        cg.clip(to: body)
        func label(_ value: String, bold: Bool, height: CGFloat) {
            let rect = CGRect(x: body.minX, y: y, width: body.width, height: height)
            (value as NSString).draw(in: rect, withAttributes: [
                .font: DocsPageLayout.font(style.face, size: bold ? 16 : 10.5, bold: bold),
                .foregroundColor: ink])
            y += height + 3
        }
        if style.showTitle { label(String(doc.title.prefix(90)), bold: true, height: 21) }
        var renderedAsset = false
        for row in rows(doc) where y + 10 < body.maxY {
            if row.block?.content == .pageBreak { break }
            if !row.text.isEmpty {
                label(row.text, bold: row.block?.kind == .section, height: row.text.count > 40 ? 28 : 18)
            }
            guard !renderedAsset, y + 16 < body.maxY else { continue }
            func owns(_ anchor: Int?) -> Bool {
                guard let anchor else { return false }
                return anchor >= row.offsets.location && anchor <= NSMaxRange(row.offsets)
            }
            let box = CGRect(x: body.minX, y: y, width: body.width, height: min(70, body.maxY - y))
            if case .whiteboard(let id)? = row.block?.content {
                let entry = DocsPrivateBoardRules.entry(for: id, in: doc)
                cg.setFillColor(ink.withAlphaComponent(0.06).cgColor)
                cg.fill(box)
                if let preview = image(entry?.previewFilename) { paint(preview, box, fit: true) }
            } else if let item = doc.images.prefix(32).first(where: { $0.isAnchored && owns($0.anchorCharIndex) }),
                      let photo = image(item.assetFilename) {
                paint(photo, box, fit: true)
            } else {
                let table = doc.tables.prefix(16).first { $0.isAnchored && owns($0.anchorCharIndex) }
                let collection = doc.collectionReferences.prefix(16).contains { owns($0.position(in: doc).textIndex) }
                guard table != nil || collection else { continue }
                if collection { label("Collection", bold: true, height: 20) }
                let cols = max(1, min(4, table?.columns ?? 3))
                let n = max(1, min(4, table?.rows ?? 3))
                cg.setStrokeColor(ink.withAlphaComponent(0.22).cgColor)
                cg.setLineWidth(0.5)
                for r in 0..<n {
                    for c in 0..<cols {
                        let width = body.width / CGFloat(cols)
                        let rect = CGRect(x: body.minX + CGFloat(c) * width, y: y + CGFloat(r) * 16, width: width, height: 16)
                        cg.stroke(rect)
                        if let cell = table?.cells.prefix(64).first(where: { $0.row == r && $0.col == c }) {
                            (String(cell.text.prefix(16)) as NSString).draw(in: rect.insetBy(dx: 2, dy: 2),
                                withAttributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: ink])
                        }
                    }
                }
                y += CGFloat(n) * 16 + 5
                renderedAsset = true
                continue
            }
            renderedAsset = true
            y = box.maxY + 5
        }
    }
}
