import Foundation
import UIKit
import FileParsers

/// Lays a parsed book (EPUB / FB2 / MOBI) out into a paginated, text-selectable
/// PDF so it can be imported as a page-based note and read exactly like an
/// imported PDF: page flip, Reading Mode, ink annotation and word selection all
/// come for free, and the import reuses `PDFAndExportManager.appendPDFPages`.
///
/// This lives in the App target because pagination uses UIKit/TextKit; the
/// `FileParsers` target stays Foundation-only so it still builds on macOS CI.
enum EBookPDFBuilder {

    /// US Letter at 72 pt/in — the paper size the importer gives fresh notes.
    private static let pageSize = CGSize(width: 612, height: 792)
    private static let margin = UIEdgeInsets(top: 64, left: 54, bottom: 72, right: 54)
    /// Guards against a pathological document generating an unbounded PDF.
    private static let maxPages = 400

    static func pdfData(from parsed: ParsedTextDocument, title: String) -> Data? {
        let textSize = CGSize(
            width: pageSize.width - margin.left - margin.right,
            height: pageSize.height - margin.top - margin.bottom
        )
        let body = attributedBody(from: parsed, title: title, contentWidth: textSize.width)
        let pagination = paginate(body, textSize: textSize)
        guard !pagination.containers.isEmpty else { return nil }

        let pageRect = CGRect(origin: .zero, size: pageSize)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title,
            kCGPDFContextCreator as String: "Veritas"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)

        // `pagination` is captured so the text storage outlives the layout pass.
        return renderer.pdfData { context in
            for container in pagination.containers {
                context.beginPage()
                UIColor.white.setFill()
                UIBezierPath(rect: pageRect).fill()

                let glyphRange = pagination.layout.glyphRange(for: container)
                guard glyphRange.length > 0 else { continue }
                pagination.layout.drawGlyphs(
                    forGlyphRange: glyphRange,
                    at: CGPoint(x: margin.left, y: margin.top)
                )
            }
        }
    }

    // MARK: - Text layout

    private static func attributedBody(
        from parsed: ParsedTextDocument,
        title: String,
        contentWidth: CGFloat
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        func font(size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
            var traits: UIFontDescriptor.SymbolicTraits = []
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            let base = UIFont.systemFont(ofSize: size)
            guard !traits.isEmpty else { return base }
            let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
            return UIFont(descriptor: descriptor ?? base.fontDescriptor, size: size)
        }

        func append(
            _ text: String,
            size: CGFloat,
            bold: Bool = false,
            italic: Bool = false,
            underline: Bool = false,
            color: UIColor = .black,
            spacingAfter: CGFloat = 8,
            spacingBefore: CGFloat = 0
        ) {
            guard !text.isEmpty else { return }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacingAfter
            style.paragraphSpacingBefore = spacingBefore
            style.lineHeightMultiple = 1.05
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(size: size, bold: bold, italic: italic),
                .foregroundColor: color,
                .paragraphStyle: style
            ]
            if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }

        append(title + "\n", size: 28, bold: true, spacingAfter: 6)
        if let author = parsed.author, !author.isEmpty {
            append(author + "\n", size: 14, color: .darkGray, spacingAfter: 22)
        }

        var orderedCounter = 0
        for block in parsed.blocks {
            switch block {
            case let .heading(level, runs):
                orderedCounter = 0
                let size: CGFloat
                switch level {
                case 1: size = 23
                case 2: size = 19
                case 3: size = 17
                case 4: size = 15.5
                case 5: size = 14.5
                default: size = 14
                }
                append(
                    runs.map(\.text).joined() + "\n",
                    size: size,
                    bold: true,
                    spacingAfter: 8,
                    spacingBefore: 14
                )

            case let .paragraph(runs):
                orderedCounter = 0
                append(
                    runs.map(\.text).joined() + "\n",
                    size: 13.5,
                    bold: runs.contains { $0.bold },
                    italic: runs.contains { $0.italic },
                    underline: runs.contains { $0.underline },
                    spacingAfter: 8
                )

            case let .listItem(ordered, depth, runs):
                let indent = String(repeating: "    ", count: max(0, depth))
                let marker: String
                if ordered {
                    orderedCounter += 1
                    marker = "\(orderedCounter)."
                } else {
                    orderedCounter = 0
                    marker = "\u{2022}"
                }
                append(
                    indent + marker + " " + runs.map(\.text).joined() + "\n",
                    size: 13.5,
                    bold: runs.contains { $0.bold },
                    italic: runs.contains { $0.italic },
                    spacingAfter: 3
                )

            case let .image(imageID):
                orderedCounter = 0
                guard let parsedImage = parsed.images.first(where: { $0.id == imageID }),
                      let uiImage = UIImage(data: parsedImage.data),
                      uiImage.size.width > 1, uiImage.size.height > 1 else { continue }
                let attachment = NSTextAttachment()
                attachment.image = uiImage
                let maxWidth = max(80, contentWidth - 40)
                let maxHeight: CGFloat = 420
                let scale = min(maxWidth / uiImage.size.width, maxHeight / uiImage.size.height, 1.6)
                attachment.bounds = CGRect(
                    x: 0,
                    y: -4,
                    width: uiImage.size.width * scale,
                    height: uiImage.size.height * scale
                )
                let attachmentString = NSMutableAttributedString(attachment: attachment)
                let style = NSMutableParagraphStyle()
                style.paragraphSpacing = 10
                attachmentString.append(NSAttributedString(
                    string: "\n",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 4),
                        .paragraphStyle: style
                    ]
                ))
                result.append(attachmentString)
            }
        }
        return result
    }

    // MARK: - Pagination

    /// The text storage is held alongside the layout manager because
    /// `NSLayoutManager` does not retain its `textStorage`.
    private struct Pagination {
        let storage: NSTextStorage
        let layout: NSLayoutManager
        let containers: [NSTextContainer]
    }

    private static func paginate(_ text: NSAttributedString, textSize: CGSize) -> Pagination {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)

        var containers: [NSTextContainer] = []
        while containers.count < maxPages {
            let container = NSTextContainer(size: textSize)
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            layout.addTextContainer(container)
            layout.ensureLayout(for: container)

            let glyphRange = layout.glyphRange(for: container)
            if glyphRange.length == 0 {
                // Everything fit in the previous container (or nothing is left).
                layout.removeTextContainer(at: containers.count)
                break
            }
            containers.append(container)
            if NSMaxRange(glyphRange) >= layout.numberOfGlyphs { break }
        }
        return Pagination(storage: storage, layout: layout, containers: containers)
    }
}
