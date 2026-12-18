import Foundation
import UIKit
import CoreGraphics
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
    static let pageSize = CGSize(width: 612, height: 792)
    private static let margin = UIEdgeInsets(top: 64, left: 54, bottom: 72, right: 54)
    /// High safety bound for pathological documents; supports full multi-thousand-page books.
    private static let maxPages = 10_000
    /// Rolling chunk size (~25 pages per TextKit pass) keeps layout O(N) instead of TextKit's
    /// quadratic slowdown on multi-megabyte attributed strings.
    private static let chunkCharThreshold = 48_000

    private struct StyleKey: Hashable {
        let sizeTenths: Int
        let bold: Bool
        let italic: Bool
        let underline: Bool
        let isSecondaryColor: Bool
        let spacingBeforeTenths: Int
        let spacingAfterTenths: Int
    }

    static func pdfData(from parsed: ParsedTextDocument, title: String) -> Data? {
        buildPDF(from: parsed, title: title)?.data
    }

    static func buildPDF(
        from parsed: ParsedTextDocument,
        title: String,
        shouldCancel: (() -> Bool)? = nil
    ) -> (data: Data, pageCount: Int, pageSize: CGSize)? {
        if shouldCancel?() == true { return nil }

        let textSize = CGSize(
            width: pageSize.width - margin.left - margin.right,
            height: pageSize.height - margin.top - margin.bottom
        )
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title,
            kCGPDFContextCreator as String: "Veritas"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        let tocEntries = resolvedTOCEntries(from: parsed)
        let imagesByID = Dictionary(
            parsed.images.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var styleCache: [StyleKey: [NSAttributedString.Key: Any]] = [:]
        func attributes(
            size: CGFloat,
            bold: Bool = false,
            italic: Bool = false,
            underline: Bool = false,
            secondaryColor: Bool = false,
            spacingBefore: CGFloat = 0,
            spacingAfter: CGFloat = 8
        ) -> [NSAttributedString.Key: Any] {
            let key = StyleKey(
                sizeTenths: Int((size * 10).rounded()),
                bold: bold,
                italic: italic,
                underline: underline,
                isSecondaryColor: secondaryColor,
                spacingBeforeTenths: Int((spacingBefore * 10).rounded()),
                spacingAfterTenths: Int((spacingAfter * 10).rounded())
            )
            if let cached = styleCache[key] { return cached }
            var traits: UIFontDescriptor.SymbolicTraits = []
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            let baseFont = UIFont.systemFont(ofSize: size)
            let resolvedFont: UIFont
            if traits.isEmpty {
                resolvedFont = baseFont
            } else {
                let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits)
                resolvedFont = UIFont(descriptor: descriptor ?? baseFont.fontDescriptor, size: size)
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacingAfter
            style.paragraphSpacingBefore = spacingBefore
            style.lineHeightMultiple = 1.05
            var attrs: [NSAttributedString.Key: Any] = [
                .font: resolvedFont,
                .foregroundColor: secondaryColor ? UIColor.darkGray : UIColor.black,
                .paragraphStyle: style
            ]
            if underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            styleCache[key] = attrs
            return attrs
        }

        let imageTrailingAttrs: [NSAttributedString.Key: Any] = {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 10
            return [
                .font: UIFont.systemFont(ofSize: 4),
                .paragraphStyle: style
            ]
        }()

        var emittedPages = 0
        var wasCancelled = false
        var blockFirstPage = [Int](repeating: -1, count: parsed.blocks.count)

        let data = renderer.pdfData { context in
            let buffer = NSMutableAttributedString()
            var pendingBlocks: [(blockIndex: Int, offset: Int)] = []

            func appendText(
                _ text: String,
                size: CGFloat,
                bold: Bool = false,
                italic: Bool = false,
                underline: Bool = false,
                secondaryColor: Bool = false,
                spacingBefore: CGFloat = 0,
                spacingAfter: CGFloat = 8
            ) {
                guard !text.isEmpty else { return }
                let attrs = attributes(
                    size: size,
                    bold: bold,
                    italic: italic,
                    underline: underline,
                    secondaryColor: secondaryColor,
                    spacingBefore: spacingBefore,
                    spacingAfter: spacingAfter
                )
                buffer.append(NSAttributedString(string: text, attributes: attrs))
            }

            func flushChunk(isFinal: Bool) {
                if wasCancelled || emittedPages >= maxPages { return }
                if shouldCancel?() == true {
                    wasCancelled = true
                    return
                }
                guard buffer.length > 0 else { return }

                let storage = NSTextStorage(attributedString: buffer)
                let layout = NSLayoutManager()
                layout.allowsNonContiguousLayout = true
                storage.addLayoutManager(layout)

                var containers: [NSTextContainer] = []
                var glyphRanges: [NSRange] = []
                var charRanges: [NSRange] = []
                var hitEndOfBuffer = false

                while emittedPages + containers.count < maxPages {
                    if shouldCancel?() == true {
                        wasCancelled = true
                        return
                    }
                    let container = NSTextContainer(size: textSize)
                    container.lineFragmentPadding = 0
                    container.lineBreakMode = .byWordWrapping
                    layout.addTextContainer(container)
                    layout.ensureLayout(for: container)

                    let gRange = layout.glyphRange(for: container)
                    if gRange.length == 0 {
                        layout.removeTextContainer(at: containers.count)
                        hitEndOfBuffer = true
                        break
                    }
                    let atBufferEnd = (NSMaxRange(gRange) >= layout.numberOfGlyphs)
                    if !isFinal && atBufferEnd {
                        // Hold the final partial page in `buffer` so subsequent blocks
                        // flow seamlessly onto it without artificial half-empty pages.
                        layout.removeTextContainer(at: containers.count)
                        hitEndOfBuffer = true
                        break
                    }
                    containers.append(container)
                    glyphRanges.append(gRange)
                    charRanges.append(layout.characterRange(forGlyphRange: gRange, actualGlyphRange: nil))
                    if atBufferEnd {
                        hitEndOfBuffer = true
                        break
                    }
                }

                guard !containers.isEmpty else { return }

                let consumedEnd = (isFinal && hitEndOfBuffer)
                    ? buffer.length
                    : NSMaxRange(charRanges[charRanges.count - 1])

                var blockCursor = 0
                for pageOffset in 0..<charRanges.count {
                    let pageEnd = (isFinal && pageOffset == charRanges.count - 1 && hitEndOfBuffer)
                        ? consumedEnd
                        : NSMaxRange(charRanges[pageOffset])
                    let globalPage = emittedPages + pageOffset
                    while blockCursor < pendingBlocks.count && pendingBlocks[blockCursor].offset < pageEnd {
                        let bIdx = pendingBlocks[blockCursor].blockIndex
                        if blockFirstPage[bIdx] < 0 {
                            blockFirstPage[bIdx] = globalPage
                        }
                        blockCursor += 1
                    }
                }

                for pageOffset in 0..<containers.count {
                    autoreleasepool {
                        context.beginPage()
                        UIColor.white.setFill()
                        UIBezierPath(rect: pageRect).fill()

                        let gRange = glyphRanges[pageOffset]
                        if gRange.length > 0 {
                            layout.drawGlyphs(
                                forGlyphRange: gRange,
                                at: CGPoint(x: margin.left, y: margin.top)
                            )
                        }
                    }
                    emittedPages += 1
                }

                if consumedEnd >= buffer.length {
                    buffer.setAttributedString(NSAttributedString())
                    pendingBlocks.removeAll(keepingCapacity: true)
                } else {
                    buffer.deleteCharacters(in: NSRange(location: 0, length: consumedEnd))
                    var shifted: [(blockIndex: Int, offset: Int)] = []
                    shifted.reserveCapacity(max(0, pendingBlocks.count - blockCursor))
                    for item in pendingBlocks[blockCursor...] {
                        shifted.append((item.blockIndex, max(0, item.offset - consumedEnd)))
                    }
                    pendingBlocks = shifted
                }
            }

            appendText(title + "\n", size: 28, bold: true, spacingAfter: 6)
            if let author = parsed.author, !author.isEmpty {
                appendText(author + "\n", size: 14, secondaryColor: true, spacingAfter: 22)
            }

            var orderedCounter = 0
            for (blockIndex, block) in parsed.blocks.enumerated() {
                if blockIndex & 63 == 0, shouldCancel?() == true {
                    wasCancelled = true
                    break
                }
                if emittedPages >= maxPages { break }

                pendingBlocks.append((blockIndex, buffer.length))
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
                    appendText(
                        runs.map(\.text).joined() + "\n",
                        size: size,
                        bold: true,
                        spacingBefore: 14,
                        spacingAfter: 8
                    )

                case let .paragraph(runs):
                    orderedCounter = 0
                    appendText(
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
                    appendText(
                        indent + marker + " " + runs.map(\.text).joined() + "\n",
                        size: 13.5,
                        bold: runs.contains { $0.bold },
                        italic: runs.contains { $0.italic },
                        spacingAfter: 3
                    )

                case let .image(imageID):
                    orderedCounter = 0
                    guard let parsedImage = imagesByID[imageID],
                          let uiImage = PDFAndExportManager.downsampledImage(data: parsedImage.data, maxPixelEdge: 1600.0),
                          uiImage.size.width > 1, uiImage.size.height > 1 else { continue }
                    let attachment = NSTextAttachment()
                    attachment.image = uiImage
                    let maxWidth = max(80, textSize.width - 40)
                    let maxHeight: CGFloat = 420
                    let scale = min(maxWidth / uiImage.size.width, maxHeight / uiImage.size.height, 1.6)
                    attachment.bounds = CGRect(
                        x: 0,
                        y: -4,
                        width: uiImage.size.width * scale,
                        height: uiImage.size.height * scale
                    )
                    let attachmentString = NSMutableAttributedString(attachment: attachment)
                    attachmentString.append(NSAttributedString(string: "\n", attributes: imageTrailingAttrs))
                    buffer.append(attachmentString)
                }

                if buffer.length >= chunkCharThreshold {
                    flushChunk(isFinal: false)
                }
            }

            if !wasCancelled && emittedPages < maxPages {
                flushChunk(isFinal: true)
            }

            if !wasCancelled && emittedPages > 0 && !tocEntries.isEmpty {
                var lastKnown = 0
                for idx in blockFirstPage.indices {
                    if blockFirstPage[idx] >= 0 {
                        lastKnown = blockFirstPage[idx]
                    } else {
                        blockFirstPage[idx] = lastKnown
                    }
                }
                let outlineNodes = buildCGOutlineItems(
                    entries: tocEntries,
                    blockFirstPage: blockFirstPage,
                    pageCount: emittedPages
                )
                if !outlineNodes.isEmpty {
                    let rootOutline: [CFString: Any] = [
                        kCGPDFOutlineChildren: outlineNodes
                    ]
                    CGPDFContextSetOutline(context.cgContext, rootOutline as CFDictionary)
                }
            }
        }

        guard !wasCancelled, emittedPages > 0 else { return nil }
        return (data, emittedPages, pageSize)
    }

    // MARK: - Table of Contents / PDFOutline

    private static func resolvedTOCEntries(from parsed: ParsedTextDocument) -> [ParsedTOCEntry] {
        if !parsed.tableOfContents.isEmpty {
            return parsed.tableOfContents
        }
        // Fallback for formats (or EPUBs) without NCX/NAV metadata: promote heading blocks
        // into a clean nested outline by heading level.
        struct StackItem {
            let level: Int
            var entry: ParsedTOCEntry
        }
        var roots: [ParsedTOCEntry] = []
        var stack: [StackItem] = []

        func flush(downTo level: Int) {
            while let top = stack.last, top.level >= level {
                let popped = stack.removeLast()
                if stack.isEmpty {
                    roots.append(popped.entry)
                } else {
                    stack[stack.count - 1].entry.children.append(popped.entry)
                }
            }
        }

        for (idx, block) in parsed.blocks.enumerated() {
            guard case let .heading(level, runs) = block else { continue }
            let title = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            flush(downTo: level)
            stack.append(StackItem(level: level, entry: ParsedTOCEntry(title: title, blockIndex: idx)))
        }
        flush(downTo: 0)
        return roots
    }

    private static func buildCGOutlineItems(
        entries: [ParsedTOCEntry],
        blockFirstPage: [Int],
        pageCount: Int
    ) -> [[CFString: Any]] {
        let maxPageNumber = max(1, pageCount)
        func convert(_ entry: ParsedTOCEntry) -> [CFString: Any] {
            let zeroBasedPage = blockFirstPage.indices.contains(entry.blockIndex)
                ? max(0, blockFirstPage[entry.blockIndex])
                : 0
            let oneBasedPage = min(max(zeroBasedPage + 1, 1), maxPageNumber)
            var dict: [CFString: Any] = [
                kCGPDFOutlineTitle: entry.title as CFString,
                kCGPDFOutlineDestination: NSNumber(value: oneBasedPage)
            ]
            if !entry.children.isEmpty {
                dict[kCGPDFOutlineChildren] = entry.children.map(convert)
            }
            return dict
        }
        return entries.map(convert)
    }
}
